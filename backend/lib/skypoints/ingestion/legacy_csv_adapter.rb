# frozen_string_literal: true

require "csv"

module Skypoints
  module Ingestion
    # Adapters for the legacy per-country extracts (AUS.csv, IND.csv, USA.csv).
    # Each has its own schema, date format and null convention; the adapter maps
    # them onto the canonical landing layout so the rest of the pipeline is
    # source-agnostic. Adding a source = adding a SOURCES entry.
    #
    # Their "ID" column is a per-file row number (1, 2, 3 in every file), NOT a
    # global member id, so it is kept as source_record_id and member_id stays
    # nil — staging then keys these members on the spec's key column (name).
    class LegacyCsvAdapter
      Source = Struct.new(:system, :country, :date_format, :columns, keyword_init: true) do
        def headers = columns.keys
      end

      SOURCES = [
        Source.new(
          system: "LEGACY_AUS", country: "AUS", date_format: :iso,
          columns: {
            "Unique ID" => :source_record_id, "Member Name" => :member_name, "Tier Type" => :tier_code,
            "Date of Birth" => :date_of_birth, "Date of Enrollment" => :enrollment_date,
            "Date of Flight" => :last_flight_date
          }
        ),
        Source.new(
          system: "LEGACY_IND", country: "IND", date_format: :m_d_yyyy,
          columns: {
            "ID" => :source_record_id, "Name" => :member_name, "DOB" => :date_of_birth,
            "TierCode" => :tier_code, "EnrollmentDate" => :enrollment_date,
            "Individual or Corporate" => :member_type, "Flight Date" => :last_flight_date
          }
        ),
        Source.new(
          system: "LEGACY_USA", country: "USA", date_format: :mdy_flex,
          columns: {
            "ID" => :source_record_id, "Name" => :member_name, "TierCode" => :tier_code,
            "EnrollmentDate" => :enrollment_date, "FlightDate" => :last_flight_date
          }
        )
      ].freeze

      def self.normalise_header(header) = header.to_s.strip.downcase.gsub(/[^a-z0-9]/, "")

      # Finds the source whose header set matches exactly (order-insensitive).
      def self.detect(header_row)
        wanted = header_row.compact.map { |h| normalise_header(h) }.sort
        SOURCES.find { |s| s.headers.map { |h| normalise_header(h) }.sort == wanted }
      end

      def self.source(system) = SOURCES.find { |s| s.system == system }

      def self.call(content, source: nil) = new(content, source: source).call

      def initialize(content, source: nil)
        @content = content.to_s.dup.force_encoding("UTF-8").delete_prefix("﻿")
        @source = source
      end

      def call
        rows = CSV.parse(@content, skip_blanks: true)
        header = rows.shift || []
        source = @source || self.class.detect(header)
        raise UnknownSourceFormat, "Unrecognised CSV header: #{header.join(',')}" unless source

        issues = batch_issues(source)
        records = rows.each_with_index.map do |values, idx|
          line_no = idx + 2 # header is line 1
          if values.size != header.size
            issues << Quality.error("COLUMN_COUNT_MISMATCH", "Expected #{header.size} fields, got #{values.size}",
                                    line_no: line_no, column_value: values.join(",")[0, 200])
          end
          build_record(source, header, values, line_no)
        end

        ParseResult.new(source_system: source.system, records: records, issues: issues, header: header)
      end

      private

      def build_record(source, header, values, line_no)
        attrs = { line_no: line_no, record_type: "D", source_system: source.system,
                  country: source.country, raw_line: CSV.generate_line(values).chomp }
        header.each_with_index do |name, idx|
          field = source.columns.find { |k, _| self.class.normalise_header(k) == self.class.normalise_header(name) }&.last
          attrs[field] = values[idx] if field
        end
        CanonicalRecord.new(**attrs)
      end

      def batch_issues(source)
        issues = []
        unless source.columns.value?(:date_of_birth)
          issues << Quality.warn("MISSING_OPTIONAL_COLUMN", "#{source.system} has no date of birth — Age cannot be derived",
                                 column_name: "date_of_birth")
        end
        issues << Quality.warn("NO_GLOBAL_MEMBER_ID",
                               "#{source.system} has no global member id; members are keyed on normalised name (spec key column)",
                               column_name: "member_id")
        issues
      end
    end
  end
end
