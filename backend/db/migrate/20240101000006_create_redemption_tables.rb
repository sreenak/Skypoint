# Redemption feed: raw JSON objects (jsonb) + flattened, queryable table
# keyed on txn_id (latest feed_date wins).
class CreateRedemptionTables < ActiveRecord::Migration[7.2]
  def change
    create_table :raw_redemption_feeds do |t|
      t.references :load_batch, null: false, foreign_key: true, index: false
      t.integer :line_no, null: false
      t.jsonb :payload, null: false
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index :raw_redemption_feeds, %i[load_batch_id line_no], unique: true

    create_table :redemptions, id: false do |t|
      t.string  :txn_id, limit: 50, null: false, primary_key: true
      t.string  :member_id, limit: 18, null: false
      t.date    :txn_date, null: false
      t.string  :partner, limit: 100
      t.integer :miles_redeemed, null: false
      t.string  :status, limit: 20, null: false
      t.date    :feed_date, null: false
      t.references :load_batch, null: false, foreign_key: true, index: false
      t.datetime :updated_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index :redemptions, %i[member_id txn_date]
    add_check_constraint :redemptions, "miles_redeemed > 0", name: "redemptions_miles_positive"
  end
end
