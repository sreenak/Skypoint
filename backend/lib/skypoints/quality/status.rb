# frozen_string_literal: true

require "set"

module Skypoints
  module Quality
    # Final dq_status per staged record:
    #   REJECTED   any ERROR on the record, or any batch-level ERROR
    #   DUPLICATE  identical extra copy within the file
    #   WARN       warnings only — loaded
    #   VALID      clean — loaded
    module Status
      LOADABLE = %w[VALID WARN].freeze
      ALL = %w[VALID WARN DUPLICATE REJECTED].freeze

      module_function

      def assign(staged_records, batch_issues)
        batch_blocked = batch_issues.any? { |i| i.batch_level? && i.error? }
        line_errors = batch_issues.reject(&:batch_level?).select(&:error?).map(&:line_no).to_set

        staged_records.each do |r|
          r.dq_status =
            if batch_blocked || r.errors? || line_errors.include?(r.line_no) then "REJECTED"
            elsif r.issues.any? { |i| i.rule_code == "DUPLICATE_KEY_IN_BATCH" } then "DUPLICATE"
            elsif r.warnings? then "WARN"
            else "VALID"
            end
        end
      end
    end
  end
end
