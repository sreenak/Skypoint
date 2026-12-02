# STAGING: typed + normalised + derived columns (age, stale_member) + dq_status.
# Keeps full history including rejected rows, so country targets can always be
# rebuilt and every decision is traceable to a file and line.
class CreateStgMemberProfiles < ActiveRecord::Migration[7.2]
  def change
    create_table :stg_member_profiles do |t|
      t.references :load_batch, null: false, foreign_key: true, index: false
      t.integer :line_no, null: false
      t.date    :file_date, null: false
      t.string  :source_system, null: false, limit: 50
      t.string  :source_record_id, limit: 100
      t.string  :key_strategy, null: false, limit: 10   # MEMBER_ID | NAME
      t.string  :member_key, limit: 300                  # business key for "latest record wins"
      t.string  :member_id, limit: 18
      t.string  :member_name, limit: 255
      t.date    :enrollment_date
      t.date    :last_flight_date
      t.string  :tier_code, limit: 5
      t.string  :agent_name, limit: 255
      t.string  :state_code, limit: 5
      t.string  :country_raw, limit: 100
      t.string  :country_code, limit: 3
      t.integer :post_code
      t.date    :date_of_birth
      t.string  :is_active, limit: 1
      t.string  :member_type, limit: 1
      # derived
      t.integer :age
      t.integer :days_since_flight
      t.boolean :stale_member
      t.date    :as_of_date, null: false
      t.string  :row_hash, limit: 64
      t.string  :dq_status, null: false, limit: 10       # VALID | WARN | DUPLICATE | REJECTED
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index :stg_member_profiles, %i[load_batch_id line_no], unique: true
    add_index :stg_member_profiles, %i[member_key dq_status]
    add_index :stg_member_profiles, :member_id
    add_check_constraint :stg_member_profiles, "dq_status IN ('VALID','WARN','DUPLICATE','REJECTED')",
                         name: "stg_member_profiles_dq_status_check"
  end
end
