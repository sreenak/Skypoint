# Country reference data + one target table per country (Table_India, ...).
# Exactly one row per member_key across ALL country tables ("latest record
# wins"); enforced by Pipeline::CountrySplitter and checked by
# CountryTable.duplicate_member_keys.
class CreateCountriesAndCountryTables < ActiveRecord::Migration[7.2]
  # Snapshot of Skypoints::Countries at the time of writing (migrations must not
  # depend on app code that changes later).
  COUNTRIES = [
    ["USA", "United States", "table_usa",         ["USA", "US", "UNITED STATES"]],
    ["IND", "India",         "table_india",       %w[IND IN INDIA]],
    ["AUS", "Australia",     "table_australia",   %w[AUS AU AUSTRALIA]],
    ["CAN", "Canada",        "table_canada",      %w[CAN CA CANADA]],
    ["PHL", "Philippines",   "table_philippines", %w[PHL PH PHIL PHILIPPINES]]
  ].freeze

  def up
    create_table :countries, id: false do |t|
      t.string :code, limit: 3, null: false, primary_key: true
      t.string :name, null: false
      t.string :table_name, null: false, index: { unique: true }
      t.string :aliases, array: true, default: [], null: false
    end

    COUNTRIES.each do |code, name, table, aliases|
      execute <<~SQL
        INSERT INTO countries (code, name, table_name, aliases)
        VALUES (#{quote(code)}, #{quote(name)}, #{quote(table)}, ARRAY[#{aliases.map { |a| quote(a) }.join(', ')}]::varchar[])
      SQL
      create_country_table(table, code)
    end
  end

  def down
    COUNTRIES.each { |_, _, table, _| drop_table table }
    drop_table :countries
  end

  private

  def quote(value) = connection.quote(value)

  def create_country_table(table, code)
    create_table table, id: false do |t|
      t.string  :member_key, limit: 300, null: false, primary_key: true
      t.string  :key_strategy, null: false, limit: 10
      t.string  :member_id, limit: 18
      t.string  :member_name, null: false, limit: 255
      t.date    :enrollment_date, null: false
      t.date    :last_flight_date
      t.string  :tier_code, limit: 5
      t.string  :agent_name, limit: 255
      t.string  :state_code, limit: 5
      t.string  :country_code, null: false, limit: 3
      t.integer :post_code
      t.date    :date_of_birth
      t.string  :is_active, limit: 1
      t.string  :member_type, limit: 1
      t.integer :age
      t.boolean :stale_member
      # lineage: which staged record won
      t.string  :source_system, null: false, limit: 50
      t.bigint  :load_batch_id, null: false
      t.date    :file_date, null: false
      t.integer :line_no, null: false
      t.datetime :updated_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index table, :member_id
    add_check_constraint table, "country_code = '#{code}'", name: "#{table}_country_check"
  end
end
