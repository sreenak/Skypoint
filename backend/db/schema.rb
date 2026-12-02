# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.2].define(version: 2024_01_01_000006) do

  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "countries", primary_key: "code", id: { type: :string, limit: 3 }, force: :cascade do |t|
    t.string "name", null: false
    t.string "table_name", null: false
    t.string "aliases", default: [], null: false, array: true
    t.index ["table_name"], name: "index_countries_on_table_name", unique: true
  end

  create_table "dq_issues", force: :cascade do |t|
    t.bigint "load_batch_id", null: false
    t.string "feed_type", null: false
    t.integer "line_no"
    t.string "record_key", limit: 300
    t.string "column_name", limit: 100
    t.string "column_value", limit: 1000
    t.string "rule_code", limit: 50, null: false
    t.string "severity", limit: 5, null: false
    t.string "message", limit: 2000
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["load_batch_id", "line_no"], name: "index_dq_issues_on_load_batch_id_and_line_no"
    t.index ["load_batch_id"], name: "index_dq_issues_on_load_batch_id"
    t.index ["rule_code", "severity"], name: "index_dq_issues_on_rule_code_and_severity"
  end

  create_table "load_batches", force: :cascade do |t|
    t.string "feed_type", null: false
    t.string "source_system"
    t.string "file_name", null: false
    t.date "file_date"
    t.string "checksum", null: false
    t.date "as_of_date", null: false
    t.string "status", default: "RECEIVED", null: false
    t.integer "landed_rows", default: 0, null: false
    t.integer "staged_rows", default: 0, null: false
    t.integer "valid_rows", default: 0, null: false
    t.integer "warning_rows", default: 0, null: false
    t.integer "duplicate_rows", default: 0, null: false
    t.integer "rejected_rows", default: 0, null: false
    t.integer "loaded_target_rows", default: 0, null: false
    t.integer "moved_members", default: 0, null: false
    t.text "error_message"
    t.datetime "completed_at"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.index ["checksum"], name: "index_load_batches_on_checksum", unique: true
    t.index ["feed_type", "file_date"], name: "index_load_batches_on_feed_type_and_file_date"
  end

  create_table "raw_member_profiles", force: :cascade do |t|
    t.bigint "load_batch_id", null: false
    t.integer "line_no", null: false
    t.string "record_type"
    t.text "member_name"
    t.text "member_id"
    t.text "enrollment_date"
    t.text "last_flight_date"
    t.text "tier_code"
    t.text "agent_name"
    t.text "state"
    t.text "country"
    t.text "post_code"
    t.text "date_of_birth"
    t.text "is_active"
    t.string "source_system", null: false
    t.text "source_record_id"
    t.text "member_type"
    t.text "raw_line"
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["load_batch_id", "line_no"], name: "index_raw_member_profiles_on_load_batch_id_and_line_no", unique: true
  end

  create_table "raw_redemption_feeds", force: :cascade do |t|
    t.bigint "load_batch_id", null: false
    t.integer "line_no", null: false
    t.jsonb "payload", null: false
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["load_batch_id", "line_no"], name: "index_raw_redemption_feeds_on_load_batch_id_and_line_no", unique: true
  end

  create_table "redemptions", primary_key: "txn_id", id: { type: :string, limit: 50 }, force: :cascade do |t|
    t.string "member_id", limit: 18, null: false
    t.date "txn_date", null: false
    t.string "partner", limit: 100
    t.integer "miles_redeemed", null: false
    t.string "status", limit: 20, null: false
    t.date "feed_date", null: false
    t.bigint "load_batch_id", null: false
    t.datetime "updated_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["member_id", "txn_date"], name: "index_redemptions_on_member_id_and_txn_date"
    t.check_constraint "miles_redeemed > 0", name: "redemptions_miles_positive"
  end

  create_table "stg_member_profiles", force: :cascade do |t|
    t.bigint "load_batch_id", null: false
    t.integer "line_no", null: false
    t.date "file_date", null: false
    t.string "source_system", limit: 50, null: false
    t.string "source_record_id", limit: 100
    t.string "key_strategy", limit: 10, null: false
    t.string "member_key", limit: 300
    t.string "member_id", limit: 18
    t.string "member_name", limit: 255
    t.date "enrollment_date"
    t.date "last_flight_date"
    t.string "tier_code", limit: 5
    t.string "agent_name", limit: 255
    t.string "state_code", limit: 5
    t.string "country_raw", limit: 100
    t.string "country_code", limit: 3
    t.integer "post_code"
    t.date "date_of_birth"
    t.string "is_active", limit: 1
    t.string "member_type", limit: 1
    t.integer "age"
    t.integer "days_since_flight"
    t.boolean "stale_member"
    t.date "as_of_date", null: false
    t.string "row_hash", limit: 64
    t.string "dq_status", limit: 10, null: false
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["load_batch_id", "line_no"], name: "index_stg_member_profiles_on_load_batch_id_and_line_no", unique: true
    t.index ["member_id"], name: "index_stg_member_profiles_on_member_id"
    t.index ["member_key", "dq_status"], name: "index_stg_member_profiles_on_member_key_and_dq_status"
    t.check_constraint "(dq_status)::text = ANY ((ARRAY['VALID'::character varying, 'WARN'::character varying, 'DUPLICATE'::character varying, 'REJECTED'::character varying])::text[])", name: "stg_member_profiles_dq_status_check"
  end

  create_table "table_australia", primary_key: "member_key", id: { type: :string, limit: 300 }, force: :cascade do |t|
    t.string "key_strategy", limit: 10, null: false
    t.string "member_id", limit: 18
    t.string "member_name", limit: 255, null: false
    t.date "enrollment_date", null: false
    t.date "last_flight_date"
    t.string "tier_code", limit: 5
    t.string "agent_name", limit: 255
    t.string "state_code", limit: 5
    t.string "country_code", limit: 3, null: false
    t.integer "post_code"
    t.date "date_of_birth"
    t.string "is_active", limit: 1
    t.string "member_type", limit: 1
    t.integer "age"
    t.boolean "stale_member"
    t.string "source_system", limit: 50, null: false
    t.bigint "load_batch_id", null: false
    t.date "file_date", null: false
    t.integer "line_no", null: false
    t.datetime "updated_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["member_id"], name: "index_table_australia_on_member_id"
    t.check_constraint "(country_code)::text = 'AUS'::text", name: "table_australia_country_check"
  end

  create_table "table_canada", primary_key: "member_key", id: { type: :string, limit: 300 }, force: :cascade do |t|
    t.string "key_strategy", limit: 10, null: false
    t.string "member_id", limit: 18
    t.string "member_name", limit: 255, null: false
    t.date "enrollment_date", null: false
    t.date "last_flight_date"
    t.string "tier_code", limit: 5
    t.string "agent_name", limit: 255
    t.string "state_code", limit: 5
    t.string "country_code", limit: 3, null: false
    t.integer "post_code"
    t.date "date_of_birth"
    t.string "is_active", limit: 1
    t.string "member_type", limit: 1
    t.integer "age"
    t.boolean "stale_member"
    t.string "source_system", limit: 50, null: false
    t.bigint "load_batch_id", null: false
    t.date "file_date", null: false
    t.integer "line_no", null: false
    t.datetime "updated_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["member_id"], name: "index_table_canada_on_member_id"
    t.check_constraint "(country_code)::text = 'CAN'::text", name: "table_canada_country_check"
  end

  create_table "table_india", primary_key: "member_key", id: { type: :string, limit: 300 }, force: :cascade do |t|
    t.string "key_strategy", limit: 10, null: false
    t.string "member_id", limit: 18
    t.string "member_name", limit: 255, null: false
    t.date "enrollment_date", null: false
    t.date "last_flight_date"
    t.string "tier_code", limit: 5
    t.string "agent_name", limit: 255
    t.string "state_code", limit: 5
    t.string "country_code", limit: 3, null: false
    t.integer "post_code"
    t.date "date_of_birth"
    t.string "is_active", limit: 1
    t.string "member_type", limit: 1
    t.integer "age"
    t.boolean "stale_member"
    t.string "source_system", limit: 50, null: false
    t.bigint "load_batch_id", null: false
    t.date "file_date", null: false
    t.integer "line_no", null: false
    t.datetime "updated_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["member_id"], name: "index_table_india_on_member_id"
    t.check_constraint "(country_code)::text = 'IND'::text", name: "table_india_country_check"
  end

  create_table "table_philippines", primary_key: "member_key", id: { type: :string, limit: 300 }, force: :cascade do |t|
    t.string "key_strategy", limit: 10, null: false
    t.string "member_id", limit: 18
    t.string "member_name", limit: 255, null: false
    t.date "enrollment_date", null: false
    t.date "last_flight_date"
    t.string "tier_code", limit: 5
    t.string "agent_name", limit: 255
    t.string "state_code", limit: 5
    t.string "country_code", limit: 3, null: false
    t.integer "post_code"
    t.date "date_of_birth"
    t.string "is_active", limit: 1
    t.string "member_type", limit: 1
    t.integer "age"
    t.boolean "stale_member"
    t.string "source_system", limit: 50, null: false
    t.bigint "load_batch_id", null: false
    t.date "file_date", null: false
    t.integer "line_no", null: false
    t.datetime "updated_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["member_id"], name: "index_table_philippines_on_member_id"
    t.check_constraint "(country_code)::text = 'PHL'::text", name: "table_philippines_country_check"
  end

  create_table "table_usa", primary_key: "member_key", id: { type: :string, limit: 300 }, force: :cascade do |t|
    t.string "key_strategy", limit: 10, null: false
    t.string "member_id", limit: 18
    t.string "member_name", limit: 255, null: false
    t.date "enrollment_date", null: false
    t.date "last_flight_date"
    t.string "tier_code", limit: 5
    t.string "agent_name", limit: 255
    t.string "state_code", limit: 5
    t.string "country_code", limit: 3, null: false
    t.integer "post_code"
    t.date "date_of_birth"
    t.string "is_active", limit: 1
    t.string "member_type", limit: 1
    t.integer "age"
    t.boolean "stale_member"
    t.string "source_system", limit: 50, null: false
    t.bigint "load_batch_id", null: false
    t.date "file_date", null: false
    t.integer "line_no", null: false
    t.datetime "updated_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.index ["member_id"], name: "index_table_usa_on_member_id"
    t.check_constraint "(country_code)::text = 'USA'::text", name: "table_usa_country_check"
  end

  add_foreign_key "dq_issues", "load_batches"
  add_foreign_key "raw_member_profiles", "load_batches"
  add_foreign_key "raw_redemption_feeds", "load_batches"
  add_foreign_key "redemptions", "load_batches"
  add_foreign_key "stg_member_profiles", "load_batches"
end
