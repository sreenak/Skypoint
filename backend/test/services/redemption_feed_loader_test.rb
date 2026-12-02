require "test_helper"

class RedemptionFeedLoaderTest < ActiveSupport::TestCase
  setup { load_file("SKYPOINTS_MEMBERS_20240115_093000.txt") }

  test "flattens the feed into one row per transaction and rejects invalid ones" do
    batch = load_file("SKYPOINTS_REDEMPTIONS_20240115.json")

    assert_equal "LOADED", batch.status
    assert_equal 4, batch.landed_rows, "member objects landed as jsonb"
    assert_equal %w[RX10091 RX10092 RX10093], Redemption.order(:txn_id).pluck(:txn_id)
    assert_equal 1, batch.rejected_rows
    rules = batch.dq_issues.where(record_key: "RX10094").pluck(:rule_code)
    assert_includes rules, "INVALID_MILES"
    assert_includes rules, "ORPHAN_REDEMPTION"
  end

  test "a newer feed updates PENDING to COMPLETED; an older one cannot revert it" do
    load_file("SKYPOINTS_REDEMPTIONS_20240115.json")
    load_file("SKYPOINTS_REDEMPTIONS_20240116.json")
    assert_equal "COMPLETED", Redemption.find("RX10092").status

    stale = { member_id: "223457", feed_date: "20240114",
              redemptions: [{ txn_id: "RX10092", txn_date: "20240113", partner: "SkyPoints",
                              miles_redeemed: 5000, status: "PENDING" }] }.to_json
    Pipeline::RedemptionFeedLoader.call(file_name: "old.json", content: stale, as_of_date: AS_OF)
    assert_equal "COMPLETED", Redemption.find("RX10092").status
  end

  test "redemptions join back to the member profile" do
    load_file("SKYPOINTS_REDEMPTIONS_20240115.json")
    sql = <<~SQL
      SELECT m.member_id, m.country_code, SUM(r.miles_redeemed) AS miles
      FROM (#{CountryTable.current_members_sql}) m
      JOIN redemptions r ON r.member_id = m.member_id
      GROUP BY 1, 2 ORDER BY 1
    SQL
    rows = ActiveRecord::Base.connection.select_rows(sql)
    assert_equal [["223457", "USA", 17_000], ["223458", "IND", 8_000]], rows.map { |id, c, m| [id, c, m.to_i] }
  end
end
