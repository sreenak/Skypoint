ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    AS_OF = Date.new(2024, 1, 20)

    def fixture_content(name) = File.read(file_fixture(name))

    def load_file(name, as_of: AS_OF)
      Pipeline::Dispatcher.call(file_name: name, content: fixture_content(name), as_of_date: as_of)
    end

    def country_keys(code) = CountryTable.model_for(code).pluck(:member_key).sort
  end
end
