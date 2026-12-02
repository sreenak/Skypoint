# frozen_string_literal: true

module Skypoints
  # Source systems encode "no value" in different ways (AUS extract sends the
  # literal string NULL). Everything in this list becomes a real nil.
  module NullTokens
    TOKENS = ["", "NULL", "N/A", "NA", "NONE", "NIL", "-"].freeze

    module_function

    def clean(value)
      return nil if value.nil?

      stripped = value.to_s.strip
      TOKENS.include?(stripped.upcase) ? nil : stripped
    end
  end
end
