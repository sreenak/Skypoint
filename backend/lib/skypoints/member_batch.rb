# frozen_string_literal: true

module Skypoints
  # Runs the in-memory part of a member-profile batch end to end:
  # parse (any supported source) -> transform -> record rules -> batch rules -> status.
  # Persisting and the country split live in the Rails app (set-based SQL).
  module MemberBatch
    Result = Struct.new(:parse_result, :staged_records, keyword_init: true) do
      def source_system = parse_result.source_system
      def landed_records = parse_result.records
      def batch_issues = parse_result.issues
      def all_issues = batch_issues + staged_records.flat_map(&:issues)
      def status_counts = staged_records.map(&:dq_status).tally
    end

    module_function

    def process(content, as_of_date:)
      parsed = Ingestion::SourceDetector.parse(content)
      staged = parsed.records.map { |record| Staging::Transformer.call(record, as_of_date: as_of_date) }
      Quality::BatchRules.call(staged)
      Quality::Status.assign(staged, parsed.issues)
      Result.new(parse_result: parsed, staged_records: staged)
    end
  end
end
