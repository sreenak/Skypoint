# frozen_string_literal: true

module Skypoints
  module Quality
    # One data-quality rule violation. line_no nil = batch-level issue.
    Issue = Struct.new(
      :rule_code, :severity, :line_no, :record_key, :column_name, :column_value, :message,
      keyword_init: true
    ) do
      def error?       = severity == ERROR
      def warning?     = severity == WARN
      def batch_level? = line_no.nil?
    end

    ERROR = "ERROR"
    WARN  = "WARN"

    module_function

    def error(rule_code, message, **attrs) = Issue.new(rule_code: rule_code, severity: ERROR, message: message, **attrs)
    def warn(rule_code, message, **attrs)  = Issue.new(rule_code: rule_code, severity: WARN, message: message, **attrs)
  end
end
