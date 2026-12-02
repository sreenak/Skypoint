# frozen_string_literal: true

module Skypoints
  module Quality
    # Rules that need only one record. Rationale for every rule:
    # docs/data-quality-findings.md
    class RecordRules
      VALID_ACTIVE_FLAGS = %w[A I].freeze
      VALID_MEMBER_TYPES = %w[I C].freeze
      MAX_AGE = 120
      SUSPICIOUS_AGE = 100

      DATE_COLUMNS = {
        enrollment_date: { parsed: :enrollment, mandatory: true, format: :event },
        last_flight_date: { parsed: :last_flight, mandatory: false, format: :event },
        date_of_birth: { parsed: :dob, mandatory: false, format: :dob }
      }.freeze

      def self.call(record, staged, parsed, formats:) = new(record, staged, parsed, formats).call

      def initialize(record, staged, parsed, formats)
        @record = record
        @staged = staged
        @parsed = parsed
        @formats = formats
        @issues = []
      end

      def call
        mandatory_fields
        field_lengths
        dates
        date_consistency
        age_range
        country
        domain_values
        @issues
      end

      private

      def add(severity, rule, message, column: nil, value: nil)
        @issues << Issue.new(rule_code: rule, severity: severity, message: message,
                             line_no: @staged.line_no, record_key: @staged.member_key,
                             column_name: column&.to_s, column_value: value&.to_s&.slice(0, 200))
      end

      def mandatory_fields
        add(ERROR, "MANDATORY_MISSING", "Member Name is mandatory", column: :member_name) if @staged.member_name.nil?
        if @staged.member_id.nil? && @record.source_system == Ingestion::FlatFileParser::SOURCE_SYSTEM
          add(ERROR, "MANDATORY_MISSING", "Member ID is mandatory", column: :member_id)
        end
        return unless NullTokens.clean(@record.enrollment_date).nil?

        add(ERROR, "MANDATORY_MISSING", "Enrollment Date is mandatory", column: :enrollment_date)
      end

      # Spec lengths apply to the spec feed (legacy sources use other date formats).
      def field_lengths
        return unless @record.source_system == Ingestion::FlatFileParser::SOURCE_SYSTEM

        CanonicalRecord::SPEC_LENGTHS.each do |field, max|
          value = NullTokens.clean(@record[field])
          next if value.nil? || value.length <= max

          add(ERROR, "LENGTH_EXCEEDED", "#{field} is #{value.length} chars, layout allows #{max}", column: field, value: value)
        end
      end

      def dates
        DATE_COLUMNS.each do |column, cfg|
          result = @parsed[cfg[:parsed]]
          raw = @record[column]
          format = @formats[cfg[:format]]
          if result.ambiguous?
            readings = result.readings.map(&:iso8601).join(" or ")
            add(ERROR, "AMBIGUOUS_DATE", "#{raw} could be #{readings} — refusing to guess", column: column, value: raw)
          elsif result.invalid?
            severity = cfg[:mandatory] ? ERROR : WARN
            add(severity, "INVALID_DATE", "#{raw.inspect} is not a valid #{format} date", column: column, value: raw)
          end
        end
      end

      def date_consistency
        as_of = @staged.as_of_date
        { date_of_birth: ERROR, enrollment_date: ERROR, last_flight_date: WARN }.each do |column, severity|
          value = @staged[column]
          next unless value && value > as_of

          add(severity, "FUTURE_DATE", "#{column} #{value.iso8601} is after #{as_of.iso8601}", column: column, value: value)
        end

        enrolled = @staged.enrollment_date
        flown = @staged.last_flight_date
        if enrolled && flown && flown < enrolled
          add(WARN, "FLIGHT_BEFORE_ENROLLMENT", "Last flight #{flown.iso8601} precedes enrollment #{enrolled.iso8601}",
              column: :last_flight_date, value: flown)
        end
        return unless @staged.date_of_birth && enrolled && enrolled < @staged.date_of_birth

        add(ERROR, "ENROLLED_BEFORE_BIRTH", "Enrollment precedes date of birth", column: :enrollment_date, value: enrolled)
      end

      def age_range
        age = @staged.age
        return if age.nil? || age.negative? # negative = future DOB, already reported

        if age > MAX_AGE
          add(ERROR, "AGE_OUT_OF_RANGE", "Age #{age} is above #{MAX_AGE}", column: :age, value: age)
        elsif age > SUSPICIOUS_AGE
          add(WARN, "AGE_OUT_OF_RANGE", "Age #{age} is above #{SUSPICIOUS_AGE} — verify DOB", column: :age, value: age)
        end
      end

      def country
        raw = @staged.country_raw
        if @staged.country_code.nil?
          add(ERROR, "UNKNOWN_COUNTRY", "Country #{raw.inspect} cannot be mapped to a country table", column: :country, value: raw)
        elsif raw.upcase != @staged.country_code
          add(WARN, "COUNTRY_ALIAS_NORMALISED", "#{raw} normalised to #{@staged.country_code}", column: :country, value: raw)
        end
      end

      def domain_values
        tier = @staged.tier_code
        add(WARN, "INVALID_TIER", "Tier #{tier} is not one of #{Tiers::ALL.keys.join('/')}", column: :tier_code, value: tier) if tier && !Tiers.known?(tier)

        active = @staged.is_active
        add(WARN, "INVALID_ACTIVE_FLAG", "Active flag #{active} is not A or I", column: :is_active, value: active) if active && !VALID_ACTIVE_FLAGS.include?(active)

        type = @staged.member_type
        add(WARN, "INVALID_MEMBER_TYPE", "Member type #{type} is not I or C", column: :member_type, value: type) if type && !VALID_MEMBER_TYPES.include?(type)

        raw_post = NullTokens.clean(@record.post_code)
        return unless raw_post && @staged.post_code.nil?

        add(WARN, "POST_CODE_NOT_NUMERIC", "Post Code #{raw_post} is not INT(5)", column: :post_code, value: raw_post)
      end
    end
  end
end
