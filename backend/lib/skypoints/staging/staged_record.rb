# frozen_string_literal: true

module Skypoints
  module Staging
    # A typed, normalised member record with derived columns and its DQ issues.
    StagedRecord = Struct.new(
      :line_no, :source_system, :source_record_id,
      :key_strategy, :member_key,
      :member_id, :member_name,
      :enrollment_date, :last_flight_date,
      :tier_code, :agent_name, :state_code,
      :country_raw, :country_code, :post_code,
      :date_of_birth, :is_active, :member_type,
      :age, :days_since_flight, :stale_member, :as_of_date,
      :dq_status, :row_hash,
      :issues,
      keyword_init: true
    ) do
      def errors?   = issues.any?(&:error?)
      def warnings? = issues.any?(&:warning?)
      def accepted? = %w[VALID WARN].include?(dq_status)

      def to_row
        to_h.except(:issues)
      end
    end

    StagedRecord::KEY_PREFIX_ID = "ID:"
    StagedRecord::KEY_PREFIX_NAME = "NAME:"
  end
end
