# STAGING row: typed, normalised, derived columns and dq_status.
class StagedMember < ApplicationRecord
  self.table_name = "stg_member_profiles"

  LOADABLE = Skypoints::Quality::Status::LOADABLE

  belongs_to :load_batch

  scope :loadable, -> { where(dq_status: LOADABLE) }
  scope :history_order, -> { order(file_date: :desc, last_flight_date: :desc, load_batch_id: :desc, line_no: :desc) }
end
