# frozen_string_literal: true

require "date"

module Skypoints
  # File name specification agreed with the source system:
  #   SKYPOINTS_MEMBERS_<YYYYMMDD>_<HHMMSS>.txt
  #   SKYPOINTS_REDEMPTIONS_<YYYYMMDD>.json
  # The embedded date is the business date used by "latest record wins".
  module FileName
    PATTERN = /SKYPOINTS_(?<feed>MEMBERS|REDEMPTIONS)_(?<date>\d{8})(?:_(?<time>\d{6}))?\.(?<ext>txt|dat|json)\z/i

    Info = Struct.new(:feed, :file_date, :compliant, keyword_init: true)

    module_function

    def parse(name)
      match = PATTERN.match(File.basename(name.to_s))
      return Info.new(feed: nil, file_date: nil, compliant: false) unless match

      date = DateParser.parse(match[:date], :yyyymmdd)
      Info.new(feed: match[:feed].upcase, file_date: date.date, compliant: date.ok?)
    end
  end
end
