# Access to the per-country target tables (table_india, table_usa, ...).
# The tables share one structure, so one anonymous model class is built per table.
module CountryTable
  MUTEX = Mutex.new

  module_function

  def countries = Skypoints::Countries::ALL

  def table_names = countries.map(&:table_name)

  def model_for(code)
    country = Skypoints::Countries.find(code) or raise ActiveRecord::RecordNotFound, "Unknown country #{code}"
    MUTEX.synchronize do
      @models ||= {}
      @models[country.code] ||= Class.new(ApplicationRecord) do
        self.table_name = country.table_name
        self.primary_key = "member_key"
        define_singleton_method(:name) { "CountryTable::#{country.code}" }
      end
    end
  end

  # All country tables as one relation-like SQL source (the "members_current"
  # view of docs/design.md). Built in Ruby so it never drifts from the table list.
  def current_members_sql
    table_names.map { |t| "SELECT * FROM #{ActiveRecord::Base.connection.quote_table_name(t)}" }.join(" UNION ALL ")
  end

  def find_current(member_key)
    sql = ActiveRecord::Base.sanitize_sql_array(["SELECT * FROM (#{current_members_sql}) m WHERE m.member_key = ?", member_key])
    ActiveRecord::Base.connection.select_one(sql)
  end

  def existing_member_ids(member_ids)
    return Set.new if member_ids.empty?

    conn = ActiveRecord::Base.connection
    list = member_ids.map { |id| conn.quote(id) }.join(",")
    conn.select_values("SELECT DISTINCT member_id FROM (#{current_members_sql}) m WHERE m.member_id IN (#{list})").to_set
  end

  # Invariant: a member lives in exactly one country table. Should always be empty.
  def duplicate_member_keys
    ActiveRecord::Base.connection.select_values(<<~SQL)
      SELECT member_key FROM (#{current_members_sql}) m GROUP BY member_key HAVING COUNT(*) > 1
    SQL
  end

  def counts
    conn = ActiveRecord::Base.connection
    countries.to_h do |c|
      row = conn.select_one(<<~SQL)
        SELECT COUNT(*) AS members, COUNT(*) FILTER (WHERE stale_member) AS stale
        FROM #{conn.quote_table_name(c.table_name)}
      SQL
      [c.code, { members: row["members"].to_i, stale: row["stale"].to_i }]
    end
  end
end
