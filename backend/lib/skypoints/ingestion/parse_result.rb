# frozen_string_literal: true

module Skypoints
  module Ingestion
    # Output of any source adapter.
    #   records       -> CanonicalRecord detail records
    #   issues        -> batch- or record-level issues found while parsing
    #   source_system -> drives per-source date formats in staging
    ParseResult = Struct.new(:source_system, :records, :issues, :header, :trailer_count, keyword_init: true) do
      def batch_errors? = issues.any? { |i| i.batch_level? && i.error? }
    end
  end
end
