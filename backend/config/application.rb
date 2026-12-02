require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_record/railtie"
require "action_controller/railtie"

Bundler.require(*Rails.groups)

# Framework-free domain logic (parsing, dates, DQ rules) — see lib/skypoints.rb
require_relative "../lib/skypoints"

module SkypointsApi
  class Application < Rails::Application
    config.load_defaults 7.2

    # API-only: the UI is the separate React app in ../frontend
    config.api_only = true

    config.time_zone = "UTC"
    config.active_record.default_timezone = :utc

    # Upload size guard for the demo API (real volumes go through the warehouse, see docs/design.md)
    config.x.max_upload_bytes = 50 * 1024 * 1024
    config.x.sample_data_dir = Rails.root.join("..", "sample_data").expand_path
  end
end
