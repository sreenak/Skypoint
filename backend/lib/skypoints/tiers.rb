# frozen_string_literal: true

module Skypoints
  module Tiers
    ALL = { "SLV" => "Silver", "GLD" => "Gold", "PLT" => "Platinum" }.freeze

    module_function

    def known?(code) = ALL.key?(code.to_s.upcase)
  end
end
