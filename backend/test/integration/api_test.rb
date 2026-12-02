require "test_helper"

class ApiTest < ActionDispatch::IntegrationTest
  def upload(name, as_of: "2024-01-20")
    post "/api/loads", params: { file: fixture_file_upload(name), as_of_date: as_of }
  end

  test "upload a member file and read it back" do
    upload("SKYPOINTS_MEMBERS_20240115_093000.txt")
    assert_response :created
    body = response.parsed_body
    assert_equal "LOADED", body["status"]
    assert(body["issue_summary"].any? { |i| i["rule_code"] == "MEMBER_ID_FORMAT" })

    get "/api/loads"
    assert_equal 1, response.parsed_body.size

    get "/api/countries"
    usa = response.parsed_body.find { |c| c["code"] == "USA" }
    assert_equal 1, usa["members"]

    get "/api/countries/IND"
    assert_equal ["Ravi"], response.parsed_body["members"].map { |m| m["member_name"] }
  end

  test "duplicate upload returns 409" do
    upload("IND.csv")
    upload("IND.csv")
    assert_response :conflict
  end

  test "member detail shows history across countries and redemptions" do
    upload("SKYPOINTS_MEMBERS_20240115_093000.txt")
    upload("SKYPOINTS_MEMBERS_20240116_093000.txt")
    upload("SKYPOINTS_REDEMPTIONS_20240115.json")

    get "/api/members/ID:223458"
    assert_response :success
    body = response.parsed_body
    assert_equal "USA", body["current"]["country_code"]
    assert_equal %w[USA IND], body["history"].map { |h| h["country_code"] }
    assert_equal ["RX10093"], body["redemptions"].map { |r| r["txn_id"] }
  end

  test "issues can be filtered" do
    upload("USA.csv")
    get "/api/issues", params: { rule_code: "AMBIGUOUS_DATE" }
    assert_equal 2, response.parsed_body["total"]
  end

  test "summary and invariant" do
    post "/api/demo/load_samples", params: { as_of_date: "2024-01-20" }
    assert_response :created

    get "/api/summary"
    body = response.parsed_body
    assert_empty body["invariants"]["members_in_multiple_country_tables"]
    assert_operator body["staging_status"]["REJECTED"], :>, 0
  end

  test "redemptions list flags orphans and filters by status" do
    upload("SKYPOINTS_MEMBERS_20240115_093000.txt")
    upload("SKYPOINTS_REDEMPTIONS_20240115.json")

    get "/api/redemptions"
    assert_response :success
    body = response.parsed_body
    assert_equal 3, body["total"]
    assert(body["redemptions"].all? { |r| r["member_known"] })

    get "/api/redemptions", params: { status: "pending" }
    assert_equal ["RX10092"], response.parsed_body["redemptions"].map { |r| r["txn_id"] }
  end

  test "every read endpoint responds" do
    post "/api/demo/load_samples", params: { as_of_date: "2024-01-20" }
    paths = %w[/api/summary /api/loads /api/issues /api/countries /api/countries/AUS
               /api/redemptions /api/members/NAME:MIKE] + ["/api/loads/#{LoadBatch.first.id}"]
    paths.each do |path|
      get path
      assert_response :success, path
    end
  end

  test "unknown member and country are 404" do
    get "/api/members/ID:nope"
    assert_response :not_found
    get "/api/countries/XXX"
    assert_response :not_found
  end
end
