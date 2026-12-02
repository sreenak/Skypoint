# frozen_string_literal: true

# Minimal helper for the pure-Ruby domain tests under test/lib.
# They need no Rails and no database:  ruby -Itest -e 'Dir["test/lib/**/*_test.rb"].each { |f| require_relative f }'
# (they also run as part of `bin/rails test`).
require "minitest/autorun"
require "date"
require_relative "../lib/skypoints"

module FixtureFiles
  DIR = File.expand_path("fixtures/files", __dir__)

  def fixture(name) = File.read(File.join(DIR, name))

  AS_OF = Date.new(2024, 1, 20)
end
