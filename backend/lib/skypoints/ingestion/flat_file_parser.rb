# frozen_string_literal: true

module Skypoints
  module Ingestion
    # Parses the pipe-delimited member profile file from the design document:
    #
    #   |H|Member_Name|Member_Id|Enrollment_Date|Last_Flight_Date|Tier_Code|Agent_Name|State|Country|DOB|Is_Active
    #   |D|Elena|223457|20101012|20121013|GLD|Sam|CA|USA|03051985|A
    #   |T|5                                   (optional trailer: detail record count)
    #
    # Columns are mapped by HEADER NAME, not position: the spec's layout lists
    # Post Code at position 9 but the actual file does not send it, so a
    # positional parser would silently shift DOB into Post Code.
    class FlatFileParser
      SOURCE_SYSTEM = "SKYPOINTS_SPEC"
      DELIMITER = "|"

      HEADER_ALIASES = {
        "MEMBER_NAME" => :member_name, "NAME" => :member_name,
        "MEMBER_ID" => :member_id, "MEM_ID" => :member_id,
        "ENROLLMENT_DATE" => :enrollment_date, "ENROLL_DT" => :enrollment_date,
        "LAST_FLIGHT_DATE" => :last_flight_date, "FLIGHT_DT" => :last_flight_date,
        "TIER_CODE" => :tier_code, "TIER" => :tier_code,
        "AGENT_NAME" => :agent_name,
        "STATE" => :state,
        "COUNTRY" => :country,
        "POST_CODE" => :post_code, "POSTCODE" => :post_code,
        "DOB" => :date_of_birth, "DATE_OF_BIRTH" => :date_of_birth,
        "IS_ACTIVE" => :is_active, "ACTIVE_MEMBER" => :is_active, "FLAG" => :is_active
      }.freeze

      MANDATORY_COLUMNS = %i[member_name member_id enrollment_date].freeze
      SPEC_COLUMNS = CanonicalRecord::BUSINESS_FIELDS

      def self.call(content) = new(content).call

      def initialize(content)
        @content = content.to_s.dup.force_encoding("UTF-8").delete_prefix("﻿")
        @issues = []
        @records = []
        @columns = nil
        @header = nil
        @trailer_count = nil
      end

      def call
        each_line do |line, line_no|
          fields = split(line)
          case fields.first.to_s.strip.upcase
          when "H" then read_header(fields, line_no)
          when "D" then read_detail(fields, line, line_no)
          when "T" then read_trailer(fields, line_no)
          else
            @issues << Quality.warn("UNKNOWN_RECORD_TYPE", "Line skipped: record type #{fields.first.inspect}",
                                    line_no: line_no, column_value: line[0, 100])
          end
        end
        finish
        ParseResult.new(source_system: SOURCE_SYSTEM, records: @records, issues: @issues,
                        header: @header, trailer_count: @trailer_count)
      end

      private

      def each_line
        @content.each_line.with_index(1) do |line, line_no|
          line = line.chomp
          next if line.strip.empty?

          yield line, line_no
        end
      end

      # "|D|Elena|..." -> ["D", "Elena", ...]; keeps trailing empty fields.
      def split(line)
        fields = line.split(DELIMITER, -1)
        fields.shift if line.start_with?(DELIMITER)
        fields
      end

      def read_header(fields, line_no)
        if @columns
          @issues << Quality.error("DUPLICATE_HEADER", "More than one header record", line_no: line_no)
          return
        end

        @header = fields.drop(1)
        @columns = @header.map { |name| HEADER_ALIASES[name.strip.upcase] }

        @header.zip(@columns).each do |name, col|
          next if col
          @issues << Quality.warn("UNEXPECTED_COLUMN", "Header column #{name.inspect} is not in the record layout — ignored",
                                  column_name: name)
        end

        missing = SPEC_COLUMNS - @columns.compact
        (missing & MANDATORY_COLUMNS).each do |col|
          @issues << Quality.error("HEADER_LAYOUT_MISMATCH", "Mandatory column #{col} missing from header",
                                   column_name: col.to_s)
        end
        (missing - MANDATORY_COLUMNS).each do |col|
          @issues << Quality.warn("SPEC_COLUMN_MISSING", "Record layout defines #{col} but the file does not send it",
                                  column_name: col.to_s)
        end
      end

      def read_detail(fields, line, line_no)
        unless @columns
          # batch-level: without a header no column can be mapped
          @issues << Quality.error("MISSING_HEADER", "Detail record on line #{line_no} before any |H| header record") if @records.empty? && @issues.none? { |i| i.rule_code == "MISSING_HEADER" }
          return
        end

        values = fields.drop(1)
        if values.size != @columns.size
          @issues << Quality.error("COLUMN_COUNT_MISMATCH",
                                   "Expected #{@columns.size} fields, got #{values.size}",
                                   line_no: line_no, column_value: line[0, 200])
        end

        attrs = { line_no: line_no, record_type: "D", source_system: SOURCE_SYSTEM, raw_line: line }
        @columns.each_with_index do |col, idx|
          attrs[col] = values[idx] if col
        end
        @records << CanonicalRecord.new(**attrs)
      end

      def read_trailer(fields, line_no)
        @trailer_count = Integer(fields[1].to_s.strip, exception: false)
        return if @trailer_count

        # batch-level (no line_no): an unreadable trailer means completeness cannot be proven
        @issues << Quality.error("TRAILER_COUNT_MISMATCH", "Trailer count #{fields[1].inspect} on line #{line_no} is not a number")
      end

      def finish
        if @columns.nil?
          @issues << Quality.error("MISSING_HEADER", "File has no |H| header record") unless @issues.any? { |i| i.rule_code == "MISSING_HEADER" }
        end
        return if @trailer_count.nil? || @trailer_count == @records.size

        @issues << Quality.error("TRAILER_COUNT_MISMATCH",
                                 "Trailer says #{@trailer_count} records, file has #{@records.size}")
      end
    end
  end
end
