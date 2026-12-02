# frozen_string_literal: true

require "date"

module Skypoints
  # Parses dates with an explicit, per-source format. It never guesses:
  # a value that has two valid calendar readings is reported as :ambiguous.
  #
  # Formats
  #   :yyyymmdd  20101012              (spec enrollment / flight dates)
  #   :mmddyyyy  03051985, or 3051985  (spec DOB; 7 digits = leading zero lost)
  #   :mdy_flex  12282021, 6152022     (legacy USA extract, un-padded month)
  #   :m_d_yyyy  1/1/2022, 12/1/1998   (legacy IND extract)
  #   :iso       2022-05-11            (legacy AUS extract)
  module DateParser
    Result = Struct.new(:date, :status, :readings, keyword_init: true) do
      def ok?        = status == :ok
      def blank?     = status == :blank
      def invalid?   = status == :invalid
      def ambiguous? = status == :ambiguous
    end

    FORMATS = %i[yyyymmdd mmddyyyy mdy_flex m_d_yyyy iso].freeze
    MIN_YEAR = 1900
    MAX_YEAR = 2100

    module_function

    def parse(value, format)
      raise ArgumentError, "unknown date format #{format.inspect}" unless FORMATS.include?(format)

      raw = NullTokens.clean(value)
      return Result.new(date: nil, status: :blank, readings: []) if raw.nil?

      readings = candidates(raw, format).filter_map { |y, m, d| build(y, m, d) }.uniq

      case readings.size
      when 0 then Result.new(date: nil, status: :invalid, readings: [])
      when 1 then Result.new(date: readings.first, status: :ok, readings: readings)
      else        Result.new(date: nil, status: :ambiguous, readings: readings)
      end
    end

    # Each candidate is [year, month, day] as strings; invalid ones are dropped later.
    def candidates(raw, format)
      case format
      when :yyyymmdd
        raw.match?(/\A\d{8}\z/) ? [[raw[0, 4], raw[4, 2], raw[6, 2]]] : []
      when :iso
        (m = raw.match(/\A(\d{4})-(\d{2})-(\d{2})\z/)) ? [[m[1], m[2], m[3]]] : []
      when :m_d_yyyy
        (m = raw.match(%r{\A(\d{1,2})/(\d{1,2})/(\d{4})\z})) ? [[m[3], m[1], m[2]]] : []
      when :mmddyyyy, :mdy_flex
        mdy_digit_candidates(raw)
      end
    end

    def mdy_digit_candidates(raw)
      case raw
      when /\A\d{8}\z/ then [[raw[4, 4], raw[0, 2], raw[2, 2]]]
      when /\A\d{7}\z/
        # 1052022 -> M DD YYYY (1/05/2022)  or  MM D YYYY (10/5/2022)
        [[raw[3, 4], raw[0, 1], raw[1, 2]], [raw[3, 4], raw[0, 2], raw[2, 1]]]
      else []
      end
    end

    def build(year, month, day)
      y = year.to_i
      m = month.to_i
      d = day.to_i
      return nil unless y.between?(MIN_YEAR, MAX_YEAR)
      return nil unless Date.valid_date?(y, m, d)

      Date.new(y, m, d)
    end
  end
end
