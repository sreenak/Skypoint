# frozen_string_literal: true

module Skypoints
  module Ingestion
    # Picks the right adapter for an uploaded member file from its content.
    module SourceDetector
      module_function

      def parse(content)
        text = content.to_s.dup.force_encoding("UTF-8").delete_prefix("﻿")
        first = text.each_line.find { |l| !l.strip.empty? }.to_s

        if first.start_with?("|") || first.match?(/\A[HDT]\|/)
          FlatFileParser.call(text)
        else
          LegacyCsvAdapter.call(text)
        end
      end

      # Date formats per source system and column group.
      DATE_FORMATS = {
        "SKYPOINTS_SPEC" => { event: :yyyymmdd, dob: :mmddyyyy },
        "LEGACY_AUS" => { event: :iso, dob: :iso },
        "LEGACY_IND" => { event: :m_d_yyyy, dob: :m_d_yyyy },
        "LEGACY_USA" => { event: :mdy_flex, dob: :mdy_flex }
      }.freeze

      def date_formats(source_system)
        DATE_FORMATS.fetch(source_system) { raise UnknownSourceFormat, "No date formats for #{source_system}" }
      end
    end
  end
end
