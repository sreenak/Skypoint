# frozen_string_literal: true

module Skypoints
  # One member record in the canonical *landing* layout. Every business field
  # is a String (or nil) exactly as received — typing happens in staging.
  # This is what every source adapter produces, so everything downstream is
  # identical regardless of where a record came from.
  CanonicalRecord = Struct.new(
    :line_no,
    :record_type,
    :member_name,
    :member_id,
    :enrollment_date,
    :last_flight_date,
    :tier_code,
    :agent_name,
    :state,
    :country,
    :post_code,
    :date_of_birth,
    :is_active,
    :source_system,
    :source_record_id,
    :member_type,
    :raw_line,
    keyword_init: true
  )

  CanonicalRecord::BUSINESS_FIELDS = %i[
    member_name member_id enrollment_date last_flight_date tier_code agent_name
    state country post_code date_of_birth is_active
  ].freeze

  # Field lengths from the design document's record layout (checked on raw values).
  CanonicalRecord::SPEC_LENGTHS = {
    member_name: 255, member_id: 18, enrollment_date: 8, last_flight_date: 8,
    tier_code: 5, agent_name: 255, state: 5, country: 5, post_code: 5,
    date_of_birth: 8, is_active: 1
  }.freeze
end
