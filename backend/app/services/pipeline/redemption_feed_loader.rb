require "digest"

module Pipeline
  # Loads one redemption JSON feed:
  #   RAW (jsonb, one row per member object) -> flatten -> validate
  #   -> upsert into redemptions on txn_id (newest feed_date wins, so a
  #      PENDING txn re-sent as COMPLETED is updated in place)
  #
  # Same logic as warehouse/snowflake/06_redemptions.sql.
  class RedemptionFeedLoader
    SLICE = 5_000

    def self.call(...) = new(...).call

    def initialize(file_name:, content:, as_of_date: Date.current)
      @file_name = File.basename(file_name.to_s)
      @content = content.to_s
      @as_of = as_of_date
      @checksum = Digest::SHA256.hexdigest(@content)
    end

    def call
      existing = LoadBatch.find_by(checksum: @checksum)
      raise MemberFileLoader::DuplicateFile, existing if existing

      result = Skypoints::Redemptions::Flattener.call(@content)
      flag_orphans(result)

      ActiveRecord::Base.transaction do
        batch = create_batch(result)
        land(batch)
        issues = result.all_issues
        record_issues(batch, issues)
        upserted = upsert(batch, result.loadable_rows)
        rejected = result.rows.count { |r| !r.superseded && !r.loadable? }
        batch.update!(
          status: result.issues.any?(&:error?) && result.rows.empty? ? "FAILED" : "LOADED",
          staged_rows: result.rows.size,
          valid_rows: result.rows.count { |r| r.loadable? && r.issues.empty? },
          warning_rows: result.rows.count { |r| r.loadable? && r.issues.any? },
          duplicate_rows: result.rows.count(&:superseded),
          rejected_rows: rejected,
          loaded_target_rows: upserted,
          completed_at: Time.current
        )
        batch
      end
    end

    private

    def create_batch(result)
      info = Skypoints::FileName.parse(@file_name)
      feed_date = result.rows.filter_map(&:feed_date).max
      LoadBatch.create!(feed_type: "REDEMPTION", source_system: "PARTNER_FEED", file_name: @file_name,
                        file_date: info.file_date || feed_date || @as_of, checksum: @checksum,
                        as_of_date: @as_of, status: "RECEIVED", landed_rows: result.objects)
    end

    # Orphan check needs the database (members may live in any country table).
    def flag_orphans(result)
      ids = result.rows.filter_map(&:member_id).uniq
      known = CountryTable.existing_member_ids(ids)
      result.rows.each do |row|
        next if row.member_id.nil? || known.include?(row.member_id)

        row.issues << Skypoints::Quality.warn("ORPHAN_REDEMPTION", "No member profile for #{row.member_id} (yet)",
                                              line_no: row.line_no, record_key: row.txn_id || row.member_id,
                                              column_name: "member_id", column_value: row.member_id)
      end
    end

    def land(batch)
      objects = parse_objects
      now = Time.current
      rows = objects.each_with_index.map { |obj, idx| { load_batch_id: batch.id, line_no: idx + 1, payload: obj, created_at: now } }
      rows.each_slice(SLICE) { |slice| RawRedemptionFeed.insert_all!(slice) } if rows.any?
    end

    def parse_objects
      parsed = JSON.parse(@content)
      parsed.is_a?(Array) ? parsed : [parsed]
    rescue JSON::ParserError
      @content.each_line.filter_map do |line|
        JSON.parse(line)
      rescue JSON::ParserError
        nil
      end
    end

    def record_issues(batch, issues)
      now = Time.current
      rows = issues.map do |i|
        i.to_h.merge(load_batch_id: batch.id, feed_type: "REDEMPTION",
                     column_value: i.column_value&.to_s&.truncate(1000), created_at: now)
      end
      rows.each_slice(SLICE) { |slice| DqIssue.insert_all!(slice) } if rows.any?
    end

    # INSERT ... ON CONFLICT with a guard so an older feed never overwrites a newer one.
    def upsert(batch, rows)
      return 0 if rows.empty?

      conn = ActiveRecord::Base.connection
      rows.each_slice(SLICE).sum do |slice|
        values = slice.map do |r|
          "(#{[r.txn_id, r.member_id, r.txn_date, r.partner, r.miles_redeemed, r.status, r.feed_date, batch.id]
              .map { |v| conn.quote(v) }.join(', ')}, CURRENT_TIMESTAMP)"
        end
        conn.exec_update(<<~SQL)
          INSERT INTO redemptions (txn_id, member_id, txn_date, partner, miles_redeemed, status, feed_date, load_batch_id, updated_at)
          VALUES #{values.join(",\n")}
          ON CONFLICT (txn_id) DO UPDATE SET
            member_id = EXCLUDED.member_id, txn_date = EXCLUDED.txn_date, partner = EXCLUDED.partner,
            miles_redeemed = EXCLUDED.miles_redeemed, status = EXCLUDED.status, feed_date = EXCLUDED.feed_date,
            load_batch_id = EXCLUDED.load_batch_id, updated_at = CURRENT_TIMESTAMP
          WHERE EXCLUDED.feed_date >= redemptions.feed_date
        SQL
      end
    end
  end
end
