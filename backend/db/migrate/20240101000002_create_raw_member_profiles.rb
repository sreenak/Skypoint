# RAW / LANDING: lossless copy of what the source sent. Every business column is
# text on purpose — a malformed value must never fail the load or be coerced
# (the spec's own staging table lost DOB's leading zero: 03051985 -> 3051985).
class CreateRawMemberProfiles < ActiveRecord::Migration[7.2]
  def change
    create_table :raw_member_profiles do |t|
      t.references :load_batch, null: false, foreign_key: true, index: false
      t.integer :line_no, null: false
      t.string  :record_type
      t.text :member_name
      t.text :member_id
      t.text :enrollment_date
      t.text :last_flight_date
      t.text :tier_code
      t.text :agent_name
      t.text :state
      t.text :country
      t.text :post_code
      t.text :date_of_birth
      t.text :is_active
      t.string :source_system, null: false
      t.text :source_record_id
      t.text :member_type
      t.text :raw_line
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index :raw_member_profiles, %i[load_batch_id line_no], unique: true
  end
end
