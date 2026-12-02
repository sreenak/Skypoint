require "test_helper"

class MemberFileLoaderTest < ActiveSupport::TestCase
  DAY1 = "SKYPOINTS_MEMBERS_20240115_093000.txt".freeze
  DAY2 = "SKYPOINTS_MEMBERS_20240116_093000.txt".freeze

  test "day 1 lands, stages and splits every member into its country table" do
    batch = load_file(DAY1)

    assert_equal "LOADED", batch.status
    assert_equal "SKYPOINTS_SPEC", batch.source_system
    assert_equal Date.new(2024, 1, 15), batch.file_date
    assert_equal [5, 5, 5], [batch.landed_rows, batch.staged_rows, batch.loaded_target_rows]

    assert_equal ["ID:223457"], country_keys("USA")
    assert_equal ["ID:223458"], country_keys("IND")
    assert_equal ["ID:223459"], country_keys("PHL"), "PHIL normalised to PHL"
    assert_equal ["ID:22345"], country_keys("CAN")
    assert_equal ["ID:2256"], country_keys("AUS"), "AU normalised to AUS"
  end

  test "landing keeps raw strings; staging has typed and derived columns" do
    batch = load_file(DAY1)
    raw = batch.raw_member_profiles.find_by(line_no: 2)
    assert_equal "03051985", raw.date_of_birth, "leading zero preserved in landing"

    elena = batch.staged_members.find_by(line_no: 2)
    assert_equal Date.new(1985, 3, 5), elena.date_of_birth
    assert_equal 38, elena.age
    assert_equal true, elena.stale_member
    assert_equal (AS_OF - Date.new(2012, 10, 13)).to_i, elena.days_since_flight
  end

  test "latest record wins: a member who moved country leaves the old table" do
    load_file(DAY1)
    day2 = load_file(DAY2)

    assert_equal 1, day2.moved_members
    refute_includes country_keys("IND"), "ID:223458"
    assert_includes country_keys("USA"), "ID:223458"
    ravi = CountryTable.find_current("ID:223458")
    assert_equal "GLD", ravi["tier_code"]
    assert_equal Date.new(2024, 1, 10), ravi["last_flight_date"].to_date
    assert_empty CountryTable.duplicate_member_keys
  end

  test "an older file loaded late does not overwrite a newer record" do
    load_file(DAY2)
    load_file(DAY1)

    assert_includes country_keys("USA"), "ID:223458"
    refute_includes country_keys("IND"), "ID:223458"
    assert_empty CountryTable.duplicate_member_keys
  end

  test "day 2 rejects bad rows and skips identical duplicates" do
    load_file(DAY1)
    batch = load_file(DAY2)

    assert_equal 1, batch.duplicate_rows
    assert_equal 4, batch.rejected_rows
    rules = batch.dq_issues.pluck(:rule_code)
    %w[MANDATORY_MISSING INVALID_DATE FUTURE_DATE UNKNOWN_COUNTRY DUPLICATE_KEY_IN_BATCH].each do |rule|
      assert_includes rules, rule
    end
    refute_includes country_keys("IND"), "ID:223460", "nameless member never reaches a target"
    assert_equal 1, CountryTable.model_for("USA").where(member_key: "ID:223457").count
  end

  test "same file twice is refused" do
    load_file(DAY1)
    assert_raises(Pipeline::MemberFileLoader::DuplicateFile) { load_file(DAY1) }
    assert_equal 1, LoadBatch.count
  end

  test "legacy extracts: Mike moved between AUS and USA, latest flight wins" do
    %w[AUS.csv IND.csv USA.csv].each { |f| load_file(f) }

    assert_includes country_keys("AUS"), "NAME:MIKE"
    refute_includes country_keys("USA"), "NAME:MIKE"
    assert_equal ["NAME:CRISTINA", "NAME:MIKE"], country_keys("AUS"), "Jonnathan rejected (month 13)"
    assert_equal ["NAME:SAM"], country_keys("USA"), "John rejected (ambiguous dates)"
    assert_equal 3, country_keys("IND").size
  end

  test "unrecognised file is recorded as a failed batch" do
    batch = Pipeline::MemberFileLoader.call(file_name: "x.csv", content: "foo,bar\n1,2\n", as_of_date: AS_OF)
    assert_equal "FAILED", batch.status
    assert_match(/Unrecognised CSV header/, batch.error_message)
  end
end
