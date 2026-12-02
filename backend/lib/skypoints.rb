# frozen_string_literal: true

# Pure-Ruby domain logic for the SkyPoints member pipeline.
#
# Nothing in here depends on Rails or a database: parsing, date handling,
# normalisation, derived columns and data-quality rules are plain functions
# over plain data, so they are fast to unit-test and portable (the same rules
# are expressed in SQL for Snowflake under warehouse/snowflake/).
module Skypoints
  class Error < StandardError; end
  class UnknownSourceFormat < Error; end
end

require_relative "skypoints/null_tokens"
require_relative "skypoints/date_parser"
require_relative "skypoints/countries"
require_relative "skypoints/tiers"
require_relative "skypoints/file_name"
require_relative "skypoints/canonical_record"
require_relative "skypoints/quality/issue"
require_relative "skypoints/ingestion/parse_result"
require_relative "skypoints/ingestion/flat_file_parser"
require_relative "skypoints/ingestion/legacy_csv_adapter"
require_relative "skypoints/ingestion/source_detector"
require_relative "skypoints/staging/staged_record"
require_relative "skypoints/staging/transformer"
require_relative "skypoints/quality/record_rules"
require_relative "skypoints/quality/batch_rules"
require_relative "skypoints/quality/status"
require_relative "skypoints/redemptions/flattener"
require_relative "skypoints/member_batch"
