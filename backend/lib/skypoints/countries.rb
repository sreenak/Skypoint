# frozen_string_literal: true

module Skypoints
  # Country reference data: ISO-3 code, target table and the aliases sources
  # actually send (the spec sample alone mixes USA, AU and PHIL).
  # Adding a country = one entry here + a migration creating its table.
  module Countries
    Country = Struct.new(:code, :name, :table_name, :aliases, keyword_init: true)

    ALL = [
      Country.new(code: "USA", name: "United States", table_name: "table_usa",
                  aliases: %w[USA US UNITED\ STATES]),
      Country.new(code: "IND", name: "India", table_name: "table_india",
                  aliases: %w[IND IN INDIA]),
      Country.new(code: "AUS", name: "Australia", table_name: "table_australia",
                  aliases: %w[AUS AU AUSTRALIA]),
      Country.new(code: "CAN", name: "Canada", table_name: "table_canada",
                  aliases: %w[CAN CA CANADA]),
      Country.new(code: "PHL", name: "Philippines", table_name: "table_philippines",
                  aliases: %w[PHL PH PHIL PHILIPPINES])
    ].freeze

    BY_ALIAS = ALL.each_with_object({}) do |country, map|
      country.aliases.each { |a| map[a.upcase] = country }
    end.freeze

    BY_CODE = ALL.to_h { |c| [c.code, c] }.freeze

    module_function

    # Returns the Country for a raw value, or nil when it cannot be routed.
    def resolve(raw)
      return nil if raw.nil?

      BY_ALIAS[raw.to_s.strip.upcase.squeeze(" ")]
    end

    def find(code) = BY_CODE[code.to_s.upcase]
    def codes      = BY_CODE.keys
  end
end
