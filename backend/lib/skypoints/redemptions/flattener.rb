# frozen_string_literal: true

require "json"
require "set"
require "date"

module Skypoints
  module Redemptions
    # Flattens the partner redemption feed into one row per transaction.
    #
    # Accepts a single member object, an array of them, or NDJSON:
    #   { "member_id": "223457", "feed_date": "20240115",
    #     "redemptions": [ { "txn_id": "RX10091", "txn_date": "20240110",
    #                        "partner": "AeroLink", "miles_redeemed": 12000,
    #                        "status": "COMPLETED" } ] }
    #
    # Row-level rules mirror warehouse/snowflake/06_redemptions.sql. A row with
    # an ERROR is reported but not loaded.
    class Flattener
      STATUSES = %w[COMPLETED PENDING CANCELLED REVERSED].freeze

      Row = Struct.new(:line_no, :txn_index, :member_id, :feed_date, :txn_id, :txn_date, :partner,
                       :miles_redeemed, :status, :issues, :superseded, keyword_init: true) do
        def loadable? = !superseded && issues.none?(&:error?)

        def to_row
          to_h.slice(:member_id, :feed_date, :txn_id, :txn_date, :partner, :miles_redeemed, :status)
        end
      end

      Result = Struct.new(:objects, :rows, :issues, :member_objects, :empty_objects, keyword_init: true) do
        def loadable_rows = rows.select(&:loadable?)
        def all_issues = issues + rows.flat_map(&:issues)
      end

      def self.call(content, known_member_ids: nil) = new(content, known_member_ids).call

      def initialize(content, known_member_ids)
        @content = content.to_s.dup.force_encoding("UTF-8").delete_prefix("﻿")
        @known = known_member_ids&.to_set
        @issues = []
      end

      def call
        objects = parse_objects
        rows = []
        empty = 0
        objects.each_with_index do |obj, idx|
          line_no = idx + 1
          unless obj.is_a?(Hash)
            @issues << Quality.error("MALFORMED_JSON", "Element #{line_no} is not an object", line_no: line_no)
            next
          end
          txns = obj["redemptions"]
          unless txns.is_a?(Array)
            @issues << Quality.error("MALFORMED_JSON", "redemptions must be an array", line_no: line_no,
                                     record_key: obj["member_id"].to_s, column_name: "redemptions")
            next
          end
          empty += 1 if txns.empty?
          txns.each_with_index { |txn, t_idx| rows << build_row(obj, txn, line_no, t_idx) }
        end
        mark_duplicates(rows)
        Result.new(objects: objects.size, rows: rows, issues: @issues,
                   member_objects: objects.size, empty_objects: empty)
      end

      private

      def parse_objects
        stripped = @content.strip
        return [] if stripped.empty?

        parsed = JSON.parse(stripped)
        parsed.is_a?(Array) ? parsed : [parsed]
      rescue JSON::ParserError
        # NDJSON: one object per line
        stripped.each_line.reject { |l| l.strip.empty? }.map.with_index(1) do |line, n|
          JSON.parse(line)
        rescue JSON::ParserError => e
          @issues << Quality.error("MALFORMED_JSON", "Line #{n}: #{e.message[0, 120]}")
          nil
        end.compact
      end

      def build_row(obj, txn, line_no, t_idx)
        txn = {} unless txn.is_a?(Hash)
        member_id = NullTokens.clean(obj["member_id"]&.to_s)
        feed_date = DateParser.parse(obj["feed_date"]&.to_s, :yyyymmdd)
        txn_date = DateParser.parse(txn["txn_date"]&.to_s, :yyyymmdd)
        txn_id = NullTokens.clean(txn["txn_id"]&.to_s)
        miles = txn["miles_redeemed"]
        miles_int = miles.is_a?(Integer) ? miles : Integer(miles.to_s, exception: false)
        status = NullTokens.clean(txn["status"]&.to_s)&.upcase

        row = Row.new(line_no: line_no, txn_index: t_idx, member_id: member_id, feed_date: feed_date.date,
                      txn_id: txn_id, txn_date: txn_date.date, partner: NullTokens.clean(txn["partner"]&.to_s),
                      miles_redeemed: miles_int, status: status, issues: [], superseded: false)

        add = lambda do |sev, rule, msg, col, val = nil|
          row.issues << Quality::Issue.new(rule_code: rule, severity: sev, message: msg, line_no: line_no,
                                           record_key: txn_id || member_id, column_name: col, column_value: val&.to_s)
        end

        add.(Quality::ERROR, "MANDATORY_MISSING", "member_id is mandatory", "member_id") unless member_id
        add.(Quality::ERROR, "INVALID_DATE", "feed_date must be YYYYMMDD", "feed_date", obj["feed_date"]) unless feed_date.ok?
        add.(Quality::ERROR, "MANDATORY_MISSING", "txn_id is mandatory", "txn_id") unless txn_id
        add.(Quality::ERROR, "INVALID_DATE", "txn_date must be YYYYMMDD", "txn_date", txn["txn_date"]) unless txn_date.ok?
        if txn_date.ok? && feed_date.ok? && txn_date.date > feed_date.date
          add.(Quality::WARN, "TXN_AFTER_FEED_DATE", "Transaction dated after the feed date", "txn_date", txn["txn_date"])
        end
        unless miles_int&.positive?
          add.(Quality::ERROR, "INVALID_MILES", "miles_redeemed must be a positive integer", "miles_redeemed", miles)
        end
        unless STATUSES.include?(status)
          add.(Quality::ERROR, "INVALID_STATUS", "status must be one of #{STATUSES.join('/')}", "status", txn["status"])
        end
        if member_id && @known && !@known.include?(member_id)
          add.(Quality::WARN, "ORPHAN_REDEMPTION", "No member profile for #{member_id} (yet)", "member_id", member_id)
        end
        row
      end

      # Same txn_id twice in one feed: keep the latest (feed_date, position).
      def mark_duplicates(rows)
        rows.select(&:txn_id).group_by(&:txn_id).each_value do |group|
          next if group.size < 2

          keep = group.max_by { |r| [r.feed_date || Date.new(1900), r.line_no, r.txn_index] }
          group.each do |r|
            next if r.equal?(keep)

            r.superseded = true
            r.issues << Quality.warn("DUPLICATE_KEY_IN_BATCH", "txn_id repeated in feed — latest occurrence kept",
                                     line_no: r.line_no, record_key: r.txn_id, column_name: "txn_id")
          end
        end
      end
    end
  end
end
