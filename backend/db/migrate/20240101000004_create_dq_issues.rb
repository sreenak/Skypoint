# One row per data-quality rule violation. line_no NULL = batch-level issue.
class CreateDqIssues < ActiveRecord::Migration[7.2]
  def change
    create_table :dq_issues do |t|
      t.references :load_batch, null: false, foreign_key: true
      t.string  :feed_type, null: false
      t.integer :line_no
      t.string  :record_key, limit: 300
      t.string  :column_name, limit: 100
      t.string  :column_value, limit: 1000
      t.string  :rule_code, null: false, limit: 50
      t.string  :severity, null: false, limit: 5          # ERROR | WARN
      t.string  :message, limit: 2000
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
    end
    add_index :dq_issues, %i[load_batch_id line_no]
    add_index :dq_issues, %i[rule_code severity]
  end
end
