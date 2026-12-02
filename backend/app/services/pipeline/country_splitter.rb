module Pipeline
  # STAGING -> per-country target tables, "latest record wins".
  #
  # For every member_key touched by the batch, the winner is recomputed from
  # ALL accepted staging history (not only this batch), then — in one
  # transaction — the key is removed from every country table and the winner
  # inserted into its own country's table. Consequences:
  #   * a member who moved IND -> USA leaves table_india and lands in table_usa atomically
  #   * re-running a batch or loading an older file late gives the same result (idempotent)
  #
  # Set-based SQL, same shape as warehouse/snowflake/05_country_split.sql
  # (DISTINCT ON here instead of Snowflake's QUALIFY ROW_NUMBER() = 1).
  class CountrySplitter
    Result = Struct.new(:winners, :moved, :by_country, keyword_init: true)

    COLUMNS = %w[
      member_key key_strategy member_id member_name enrollment_date last_flight_date tier_code
      agent_name state_code country_code post_code date_of_birth is_active member_type age
      stale_member source_system load_batch_id file_date line_no
    ].freeze

    # Total, deterministic order: file business date, then flight date, then load order.
    LATEST_FIRST = "member_key, file_date DESC, last_flight_date DESC NULLS LAST, load_batch_id DESC, line_no DESC".freeze

    def self.call(load_batch) = new(load_batch).call

    def initialize(load_batch)
      @batch = load_batch
      @conn = ActiveRecord::Base.connection
    end

    def call
      ActiveRecord::Base.transaction do
        build_winners
        moved = count_moved
        by_country = CountryTable.countries.to_h { |c| [c.code, replace_in(c)] }
        winners = @conn.select_value("SELECT COUNT(*) FROM split_winners").to_i
        @conn.execute("DROP TABLE IF EXISTS split_winners")
        Result.new(winners: winners, moved: moved, by_country: by_country)
      end
    end

    private

    def build_winners
      batch_id = @conn.quote(@batch.id)
      @conn.execute("DROP TABLE IF EXISTS split_winners")
      @conn.execute(<<~SQL)
        CREATE TEMP TABLE split_winners AS
        SELECT DISTINCT ON (member_key) #{COLUMNS.join(', ')}
        FROM stg_member_profiles
        WHERE dq_status IN ('VALID', 'WARN')
          AND member_key IN (
            SELECT member_key FROM stg_member_profiles
            WHERE load_batch_id = #{batch_id} AND dq_status IN ('VALID', 'WARN')
          )
        ORDER BY #{LATEST_FIRST}
      SQL
    end

    # Members whose current country table differs from the winner's.
    def count_moved
      @conn.select_value(<<~SQL).to_i
        SELECT COUNT(*) FROM split_winners w
        JOIN (#{CountryTable.current_members_sql}) m ON m.member_key = w.member_key
        WHERE m.country_code <> w.country_code
      SQL
    end

    def replace_in(country)
      table = @conn.quote_table_name(country.table_name)
      @conn.execute("DELETE FROM #{table} WHERE member_key IN (SELECT member_key FROM split_winners)")
      @conn.exec_update(<<~SQL)
        INSERT INTO #{table} (#{COLUMNS.join(', ')}, updated_at)
        SELECT #{COLUMNS.join(', ')}, CURRENT_TIMESTAMP FROM split_winners
        WHERE country_code = #{@conn.quote(country.code)}
      SQL
    end
  end
end
