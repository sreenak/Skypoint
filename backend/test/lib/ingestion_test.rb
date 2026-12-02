# frozen_string_literal: true

require_relative "../lib_helper"

class FlatFileParserTest < Minitest::Test
  include FixtureFiles

  def parse(text) = Skypoints::Ingestion::FlatFileParser.call(text)

  def test_parses_spec_sample_by_header_name
    result = parse(fixture("SKYPOINTS_MEMBERS_20240115_093000.txt"))

    assert_equal 5, result.records.size
    elena = result.records.first
    assert_equal "Elena", elena.member_name
    assert_equal "223457", elena.member_id
    assert_equal "03051985", elena.date_of_birth, "DOB must stay a string with its leading zero"
    assert_equal "USA", elena.country
    assert_nil elena.post_code
    assert_equal 2, elena.line_no
  end

  def test_reports_post_code_missing_from_file_but_present_in_spec
    result = parse(fixture("SKYPOINTS_MEMBERS_20240115_093000.txt"))
    issue = result.issues.find { |i| i.rule_code == "SPEC_COLUMN_MISSING" }
    assert issue
    assert_equal "post_code", issue.column_name
    refute result.batch_errors?
  end

  def test_columns_in_any_order_and_with_post_code
    text = "|H|Member_Id|Member_Name|Enrollment_Date|Last_Flight_Date|Tier_Code|Agent_Name|State|Country|Post_Code|DOB|Is_Active\n" \
           "|D|1|Ann|20200101|20200201|GLD|Sam|CA|USA|90210|01011990|A\n"
    rec = parse(text).records.first
    assert_equal "Ann", rec.member_name
    assert_equal "90210", rec.post_code
    assert_equal "01011990", rec.date_of_birth
  end

  def test_missing_header_is_a_batch_error
    result = parse("|D|Elena|223457|20101012|20121013|GLD|Sam|CA|USA|03051985|A\n")
    assert result.batch_errors?
    assert_equal ["MISSING_HEADER"], result.issues.map(&:rule_code)
  end

  def test_missing_mandatory_header_column_is_a_batch_error
    result = parse("|H|Member_Name|Enrollment_Date\n|D|Elena|20101012\n")
    assert result.batch_errors?
    assert_includes result.issues.map(&:rule_code), "HEADER_LAYOUT_MISMATCH"
  end

  def test_column_count_mismatch_flags_the_line
    text = "|H|Member_Name|Member_Id|Enrollment_Date\n|D|Elena|223457\n"
    issue = parse(text).issues.find { |i| i.rule_code == "COLUMN_COUNT_MISMATCH" }
    assert_equal 2, issue.line_no
    assert issue.error?
  end

  def test_trailer_count_checked
    header = "|H|Member_Name|Member_Id|Enrollment_Date\n"
    ok = parse("#{header}|D|A|1|20200101\n|T|1\n")
    refute ok.batch_errors?

    bad = parse("#{header}|D|A|1|20200101\n|T|2\n")
    assert bad.batch_errors?
    assert_equal "TRAILER_COUNT_MISMATCH", bad.issues.last.rule_code
  end

  def test_windows_line_endings_and_bom
    text = "﻿|H|Member_Name|Member_Id|Enrollment_Date\r\n|D|Elena|223457|20101012\r\n"
    rec = parse(text).records.first
    assert_equal "20101012", rec.enrollment_date
  end
end

class LegacyCsvAdapterTest < Minitest::Test
  include FixtureFiles

  def parse(name) = Skypoints::Ingestion::LegacyCsvAdapter.call(fixture(name))

  def test_detects_each_country_extract
    assert_equal "LEGACY_AUS", parse("AUS.csv").source_system
    assert_equal "LEGACY_IND", parse("IND.csv").source_system
    assert_equal "LEGACY_USA", parse("USA.csv").source_system
  end

  def test_row_number_is_not_used_as_member_id
    mike = parse("AUS.csv").records.first
    assert_nil mike.member_id
    assert_equal "1", mike.source_record_id
    assert_equal "AUS", mike.country
  end

  def test_india_individual_corporate_flag_mapped
    assert_equal %w[I C I], parse("IND.csv").records.map(&:member_type)
  end

  def test_usa_extract_flags_missing_dob_column
    assert_includes parse("USA.csv").issues.map(&:rule_code), "MISSING_OPTIONAL_COLUMN"
  end

  def test_unknown_csv_raises
    assert_raises(Skypoints::UnknownSourceFormat) do
      Skypoints::Ingestion::LegacyCsvAdapter.call("foo,bar\n1,2\n")
    end
  end
end

class SourceDetectorAndFileNameTest < Minitest::Test
  include FixtureFiles

  def test_routes_pipe_file_and_csv
    assert_equal "SKYPOINTS_SPEC",
                 Skypoints::Ingestion::SourceDetector.parse(fixture("SKYPOINTS_MEMBERS_20240115_093000.txt")).source_system
    assert_equal "LEGACY_IND", Skypoints::Ingestion::SourceDetector.parse(fixture("IND.csv")).source_system
  end

  def test_file_name_spec
    info = Skypoints::FileName.parse("in/SKYPOINTS_MEMBERS_20240116_093000.txt")
    assert info.compliant
    assert_equal "MEMBERS", info.feed
    assert_equal Date.new(2024, 1, 16), info.file_date

    refute Skypoints::FileName.parse("AUS.csv").compliant
  end

  def test_country_aliases
    assert_equal "AUS", Skypoints::Countries.resolve("AU").code
    assert_equal "PHL", Skypoints::Countries.resolve(" phil ").code
    assert_nil Skypoints::Countries.resolve("CHN")
  end
end
