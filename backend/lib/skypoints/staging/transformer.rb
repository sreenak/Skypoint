# frozen_string_literal: true

require "digest"

module Skypoints
  module Staging
    # Landing (all strings) -> staging (typed + derived) for one record.
    #
    # Derived columns
    #   age               full years between date_of_birth and as_of_date
    #   days_since_flight as_of_date - last_flight_date (enrollment date if never flown)
    #   stale_member      days_since_flight > 90
    #
    # as_of_date is explicit (not Date.today inside the logic) so re-runs of a
    # historical batch and tests are reproducible.
    class Transformer
      STALE_AFTER_DAYS = 90

      # Staging column widths (spec record layout); values beyond these are
      # flagged LENGTH_EXCEEDED by the rules and truncated here so the row can
      # still be stored for investigation.
      WIDTHS = { member_id: 18, member_name: 255, tier_code: 5, agent_name: 255,
                 state_code: 5, is_active: 1, member_type: 1 }.freeze

      Parsed = Struct.new(:enrollment, :last_flight, :dob, keyword_init: true)

      def self.call(record, as_of_date:) = new(record, as_of_date: as_of_date).call

      def initialize(record, as_of_date:)
        @record = record
        @as_of = as_of_date
        @formats = Ingestion::SourceDetector.date_formats(record.source_system)
      end

      def call
        parsed = parse_dates
        member_id = NullTokens.clean(@record.member_id)
        member_name = NullTokens.clean(@record.member_name)&.squeeze(" ")
        country = Countries.resolve(NullTokens.clean(@record.country))
        dob = parsed.dob.date
        activity_date = parsed.last_flight.date || parsed.enrollment.date
        days_since = activity_date && (@as_of - activity_date).to_i

        staged = StagedRecord.new(
          line_no: @record.line_no,
          source_system: @record.source_system,
          source_record_id: NullTokens.clean(@record.source_record_id),
          key_strategy: member_id ? "MEMBER_ID" : "NAME",
          member_key: member_key(member_id, member_name),
          member_id: fit(member_id, :member_id),
          member_name: fit(member_name, :member_name),
          enrollment_date: parsed.enrollment.date,
          last_flight_date: parsed.last_flight.date,
          tier_code: fit(NullTokens.clean(@record.tier_code)&.upcase, :tier_code),
          agent_name: fit(NullTokens.clean(@record.agent_name), :agent_name),
          state_code: fit(NullTokens.clean(@record.state)&.upcase, :state_code),
          country_raw: NullTokens.clean(@record.country),
          country_code: country&.code,
          post_code: integer_or_nil(NullTokens.clean(@record.post_code)),
          date_of_birth: dob,
          is_active: fit(NullTokens.clean(@record.is_active)&.upcase, :is_active),
          member_type: fit(NullTokens.clean(@record.member_type)&.upcase, :member_type),
          age: dob && self.class.age_on(dob, @as_of),
          days_since_flight: days_since,
          stale_member: days_since && days_since > STALE_AFTER_DAYS,
          as_of_date: @as_of,
          dq_status: "PENDING",
          issues: []
        )
        staged.row_hash = row_hash(staged)
        staged.issues.concat(Quality::RecordRules.call(@record, staged, parsed, formats: @formats))
        staged
      end

      def self.age_on(dob, as_of)
        years = as_of.year - dob.year
        years -= 1 if (as_of.month * 100) + as_of.day < (dob.month * 100) + dob.day
        years
      end

      private

      def parse_dates
        Parsed.new(
          enrollment: DateParser.parse(@record.enrollment_date, @formats[:event]),
          last_flight: DateParser.parse(@record.last_flight_date, @formats[:event]),
          dob: DateParser.parse(@record.date_of_birth, @formats[:dob])
        )
      end

      # Prefixed so an id and a name can never collide in the key space.
      def member_key(member_id, member_name)
        return "#{StagedRecord::KEY_PREFIX_ID}#{member_id}" if member_id
        return "#{StagedRecord::KEY_PREFIX_NAME}#{member_name.upcase}" if member_name

        nil
      end

      def fit(value, column)
        value && value[0, WIDTHS.fetch(column)]
      end

      def integer_or_nil(value)
        value&.match?(/\A\d{1,5}\z/) ? value.to_i : nil
      end

      # Fingerprint of the business content: identical duplicates share it.
      def row_hash(staged)
        Digest::SHA256.hexdigest(
          staged.to_h.values_at(:member_key, :member_name, :enrollment_date, :last_flight_date, :tier_code,
                                :agent_name, :state_code, :country_code, :post_code, :date_of_birth,
                                :is_active, :member_type).map(&:to_s).join("\u0001")
        )
      end
    end
  end
end
