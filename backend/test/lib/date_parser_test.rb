# frozen_string_literal: true

require_relative "../lib_helper"

class DateParserTest < Minitest::Test
  P = Skypoints::DateParser

  def test_spec_yyyymmdd
    assert_equal Date.new(2010, 10, 12), P.parse("20101012", :yyyymmdd).date
  end

  def test_spec_dob_mmddyyyy_with_leading_zero
    assert_equal Date.new(1985, 3, 5), P.parse("03051985", :mmddyyyy).date
  end

  def test_dob_that_lost_its_leading_zero_is_still_unambiguous
    # staging table in the spec shows 3051985; only 3/05/1985 is a real date (30/5 is not a month)
    result = P.parse("3051985", :mmddyyyy)
    assert result.ok?
    assert_equal Date.new(1985, 3, 5), result.date
  end

  def test_impossible_month_is_invalid
    assert P.parse("2021-13-13", :iso).invalid?
    assert P.parse("20231345", :yyyymmdd).invalid?
  end

  def test_unpadded_usa_dates_with_one_reading
    assert_equal Date.new(2022, 6, 15), P.parse("6152022", :mdy_flex).date
    assert_equal Date.new(2022, 8, 20), P.parse("8202022", :mdy_flex).date
    assert_equal Date.new(2021, 12, 28), P.parse("12282021", :mdy_flex).date
  end

  def test_unpadded_usa_dates_with_two_readings_are_ambiguous
    result = P.parse("1052022", :mdy_flex)
    assert result.ambiguous?
    assert_nil result.date
    assert_equal [Date.new(2022, 1, 5), Date.new(2022, 10, 5)], result.readings

    assert P.parse("1152022", :mdy_flex).ambiguous?
  end

  def test_india_slash_format
    assert_equal Date.new(1998, 12, 1), P.parse("12/1/1998", :m_d_yyyy).date
    assert_equal Date.new(2022, 1, 1), P.parse("1/1/2022", :m_d_yyyy).date
  end

  def test_null_tokens_are_blank_not_invalid
    %w[NULL null N/A].push("", "  ", nil).each do |v|
      assert P.parse(v, :iso).blank?, "expected #{v.inspect} to be blank"
    end
  end

  def test_wrong_shape_for_format_is_invalid
    assert P.parse("2022-05-11", :yyyymmdd).invalid?
    assert P.parse("abc", :mdy_flex).invalid?
  end

  def test_implausible_years_rejected
    assert P.parse("18001231", :yyyymmdd).invalid?
  end

  def test_unknown_format_raises
    assert_raises(ArgumentError) { P.parse("20200101", :dd_mm) }
  end
end
