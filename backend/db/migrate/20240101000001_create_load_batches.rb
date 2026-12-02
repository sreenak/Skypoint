# One row per inbound file: lineage, status and row counts at every layer
# (row-count reconciliation landing -> staging -> targets).
class CreateLoadBatches < ActiveRecord::Migration[7.2]
  def change
    create_table :load_batches do |t|
      t.string  :feed_type, null: false          # MEMBER_PROFILE | REDEMPTION
      t.string  :source_system                   # SKYPOINTS_SPEC | LEGACY_AUS | PARTNER_FEED ...
      t.string  :file_name, null: false
      t.date    :file_date                       # business date from the file name spec
      t.string  :checksum, null: false           # sha256 of content: same file is never loaded twice
      t.date    :as_of_date, null: false         # reference date for Age / Stale_Member
      t.string  :status, null: false, default: "RECEIVED" # RECEIVED | LOADED | FAILED
      t.integer :landed_rows, default: 0, null: false
      t.integer :staged_rows, default: 0, null: false
      t.integer :valid_rows, default: 0, null: false
      t.integer :warning_rows, default: 0, null: false
      t.integer :duplicate_rows, default: 0, null: false
      t.integer :rejected_rows, default: 0, null: false
      t.integer :loaded_target_rows, default: 0, null: false
      t.integer :moved_members, default: 0, null: false
      t.text    :error_message
      t.datetime :completed_at
      t.timestamps
    end
    add_index :load_batches, :checksum, unique: true
    add_index :load_batches, %i[feed_type file_date]
  end
end
