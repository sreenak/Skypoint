# frozen_string_literal: true

require_relative "../lib_helper"

class TransformerTest < Minitest::Test
  include FixtureFiles

  def record(**overrides)
    Skypoints::CanonicalRecord.new(
      line_no: 2, record_type: "D", source_system: "SKYPOINTS_SPEC",
      member_name: "Elena", member_id: "223457", enrollment_date: "20101012",
      last_flight_date: "20231201", tier_code: "GLD", agent_name: "Sam", state: "CA",
      country: "USA", date_of_birth: "03051985", is_active: "A", **overrides
    )
  end

  def stage(as_of: AS_OF, **overrides)
    Skypoints::Staging::Transformer.call(record(**overrides), as_of_date: as_of)
  end

  def test_age_is_full_years_and_birthday_aware
    assert_equal 38, stage(as_of: Date.new(2024, 3, 4)).age
    assert_equal 39, stage(as_of: Date.new(2024, 3, 5)).age
  end

  def test_age_nil_without_dob
    assert_nil stage(date_of_birth: "NULL").age
  end

  def test_stale_member_boundary_is_strictly_more_than_90_days
    flight = Date.new(2023, 12, 1)
    assert_equal false, stage(as_of: flight + 90).stale_member
    assert_equal true, stage(as_of: flight + 91).stale_member
    assert_equal 91, stage(as_of: flight + 91).days_since_flight
  end

  def test_stale_falls_back_to_enrollment_when_never_flown
    staged = stage(last_flight_date: nil, enrollment_date: "20240101", as_of: Date.new(2024, 1, 20))
    assert_equal 19, staged.days_since_flight
    assert_equal false, staged.stale_member
  end

  def test_member_key_prefers_member_id_and_falls_back_to_name
    assert_equal "ID:223457", stage.member_key
    assert_equal "MEMBER_ID", stage.key_strategy

    by_name = stage(member_id: nil, member_name: "  mike ", source_system: "LEGACY_AUS",
                    enrollment_date: "2022-05-11", last_flight_date: nil, date_of_birth: nil)
    assert_equal "NAME:MIKE", by_name.member_key
    assert_equal "NAME", by_name.key_strategy
  end

  def test_country_normalised
    assert_equal "AUS", stage(country: "AU").country_code
    assert_equal "AU", stage(country: "AU").country_raw
  end

  def rules(staged) = staged.issues.map(&:rule_code)

  def test_mandatory_fields
    assert_includes rules(stage(member_name: "")), "MANDATORY_MISSING"
    assert_includes rules(stage(member_id: "NULL")), "MANDATORY_MISSING"
    assert_includes rules(stage(enrollment_date: nil)), "MANDATORY_MISSING"
  end

  def test_invalid_mandatory_date_is_error_optional_is_warning
    enr = stage(enrollment_date: "20231345").issues.find { |i| i.rule_code == "INVALID_DATE" }
    assert enr.error?
    dob = stage(date_of_birth: "99999999").issues.find { |i| i.rule_code == "INVALID_DATE" }
    assert dob.warning?
  end

  def test_length_exceeded
    issue = stage(tier_code: "GOLDEN").issues.find { |i| i.rule_code == "LENGTH_EXCEEDED" }
    assert_equal "tier_code", issue.column_name
    assert issue.error?
  end

  def test_unknown_country_is_error_alias_is_warning
    assert stage(country: "CHN").issues.find { |i| i.rule_code == "UNKNOWN_COUNTRY" }.error?
    assert stage(country: "PHIL").issues.find { |i| i.rule_code == "COUNTRY_ALIAS_NORMALISED" }.warning?
  end

  def test_future_and_inconsistent_dates
    assert_includes rules(stage(date_of_birth: "11302030")), "FUTURE_DATE"
    assert_includes rules(stage(last_flight_date: "20090101")), "FLIGHT_BEFORE_ENROLLMENT"
  end

  def test_age_range
    assert stage(date_of_birth: "01011910").issues.find { |i| i.rule_code == "AGE_OUT_OF_RANGE" }.warning?
  end

  def test_domain_values
    assert_includes rules(stage(tier_code: "BRZ")), "INVALID_TIER"
    assert_includes rules(stage(is_active: "X")), "INVALID_ACTIVE_FLAG"
    assert_includes rules(stage(post_code: "9A")), "POST_CODE_NOT_NUMERIC"
  end

  def test_clean_record_has_no_issues
    assert_empty stage.issues
  end
end

class MemberBatchTest < Minitest::Test
  include FixtureFiles

  def process(name) = Skypoints::MemberBatch.process(fixture(name), as_of_date: AS_OF)

  def by_line(result) = result.staged_records.to_h { |r| [r.line_no, r] }

  def test_spec_day1_all_loadable_with_warnings_for_truncated_ids_and_aliases
    result = process("SKYPOINTS_MEMBERS_20240115_093000.txt")
    assert_equal({ "VALID" => 2, "WARN" => 3 }, result.status_counts)
    nora = result.staged_records.find { |r| r.member_name == "Nora" }
    assert_includes nora.issues.map(&:rule_code), "MEMBER_ID_FORMAT"
  end

  def test_day2_duplicates_and_rejections
    lines = by_line(process("SKYPOINTS_MEMBERS_20240116_093000.txt"))
    assert_equal "VALID", lines[3].dq_status
    assert_equal "DUPLICATE", lines[4].dq_status, "identical second copy of Elena"
    assert_equal "REJECTED", lines[5].dq_status, "missing name"
    assert_equal "REJECTED", lines[6].dq_status, "month 13"
    assert_equal "REJECTED", lines[7].dq_status, "DOB in the future"
    assert_equal "REJECTED", lines[8].dq_status, "country CHN cannot be routed"
  end

  def test_conflicting_duplicate_keys_reject_every_copy
    text = "|H|Member_Name|Member_Id|Enrollment_Date|Country\n" \
           "|D|Ann|1|20200101|USA\n|D|Ann|1|20200101|IND\n"
    result = Skypoints::MemberBatch.process(text, as_of_date: AS_OF)
    assert_equal %w[REJECTED REJECTED], result.staged_records.map(&:dq_status)
  end

  def test_same_name_different_ids_warns_about_spec_key_column
    text = "|H|Member_Name|Member_Id|Enrollment_Date|Country\n" \
           "|D|Ann|100001|20200101|USA\n|D|Ann|100002|20200101|IND\n"
    result = Skypoints::MemberBatch.process(text, as_of_date: AS_OF)
    assert(result.staged_records.all? { |r| r.issues.map(&:rule_code).include?("DUPLICATE_NAME") })
  end

  def test_batch_level_error_rejects_whole_file
    text = "|H|Member_Name|Member_Id|Enrollment_Date|Country\n|D|Ann|1|20200101|USA\n|T|7\n"
    result = Skypoints::MemberBatch.process(text, as_of_date: AS_OF)
    assert_equal ["REJECTED"], result.staged_records.map(&:dq_status)
  end

  def test_aus_extract_null_dob_and_month_13
    lines = by_line(process("AUS.csv"))
    assert_equal "VALID", lines[2].dq_status, "Mike: NULL DOB is just missing"
    assert_nil lines[2].age
    assert_equal "REJECTED", lines[3].dq_status, "Jonnathan: 2021-13-13"
  end

  def test_usa_extract_ambiguous_dates_rejected
    john = process("USA.csv").staged_records.find { |r| r.member_name == "John" }
    assert_equal "REJECTED", john.dq_status
    assert_equal %w[AMBIGUOUS_DATE AMBIGUOUS_DATE], john.issues.map(&:rule_code)
  end

  def test_india_extract_ages
    ages = process("IND.csv").staged_records.to_h { |r| [r.member_name, r.age] }
    assert_equal({ "Vikas" => 25, "Rahul" => 41, "Sameer" => 71 }, ages)
  end
end

class RedemptionFlattenerTest < Minitest::Test
  include FixtureFiles

  F = Skypoints::Redemptions::Flattener

  def test_flattens_nested_array_one_row_per_txn
    result = F.call(fixture("SKYPOINTS_REDEMPTIONS_20240115.json"))
    assert_equal %w[RX10091 RX10092 RX10093 RX10094], result.rows.map(&:txn_id)
    first = result.rows.first
    assert_equal "223457", first.member_id
    assert_equal Date.new(2024, 1, 15), first.feed_date
    assert_equal Date.new(2024, 1, 10), first.txn_date
    assert_equal 12_000, first.miles_redeemed
    assert_equal 1, result.empty_objects
  end

  def test_single_object_feed
    result = F.call(fixture("SKYPOINTS_REDEMPTIONS_20240116.json"))
    assert_equal [["RX10092", "COMPLETED"]], result.rows.map { |r| [r.txn_id, r.status] }
  end

  def test_invalid_rows_not_loadable
    result = F.call(fixture("SKYPOINTS_REDEMPTIONS_20240115.json"), known_member_ids: %w[223457 223458])
    bad = result.rows.find { |r| r.txn_id == "RX10094" }
    refute bad.loadable?
    assert_equal %w[TXN_AFTER_FEED_DATE INVALID_MILES INVALID_STATUS ORPHAN_REDEMPTION], bad.issues.map(&:rule_code)
    assert_equal 3, result.loadable_rows.size
  end

  def test_duplicate_txn_in_feed_keeps_latest
    json = <<~JSON
      {"member_id":"1","feed_date":"20240101","redemptions":[{"txn_id":"T1","txn_date":"20240101","partner":"A","miles_redeemed":5,"status":"PENDING"}]}
      {"member_id":"1","feed_date":"20240102","redemptions":[{"txn_id":"T1","txn_date":"20240101","partner":"A","miles_redeemed":5,"status":"COMPLETED"}]}
    JSON
    result = F.call(json)
    assert_equal ["COMPLETED"], result.loadable_rows.map(&:status)
  end

  def test_malformed_json_reported
    result = F.call("{not json")
    assert_equal ["MALFORMED_JSON"], result.issues.map(&:rule_code)
  end
end
