module Pipeline
  # Loads the repository's sample_data in a meaningful order for a live demo:
  #   1. legacy country extracts (Mike appears in AUS and USA -> latest wins)
  #   2. day 1 spec file + redemption feed
  #   3. day 2 spec file (Ravi moves IND -> USA, duplicates, bad rows) + feed
  #      (RX10092 PENDING -> COMPLETED)
  module SampleDataLoader
    ORDER = %w[
      legacy_country_extracts/AUS.csv
      legacy_country_extracts/IND.csv
      legacy_country_extracts/USA.csv
      day1/SKYPOINTS_MEMBERS_20240115_093000.txt
      day1/SKYPOINTS_REDEMPTIONS_20240115.json
      day2/SKYPOINTS_MEMBERS_20240116_093000.txt
      day2/SKYPOINTS_REDEMPTIONS_20240116.json
    ].freeze

    module_function

    def call(dir: Rails.configuration.x.sample_data_dir, as_of_date: Date.current)
      ORDER.filter_map do |relative|
        path = File.join(dir, relative)
        next unless File.exist?(path)

        Dispatcher.call(file_name: File.basename(path), content: File.read(path), as_of_date: as_of_date)
      rescue MemberFileLoader::DuplicateFile => e
        e.existing_batch
      end
    end

    # Wipes every pipeline table (demo/reset only).
    def reset!
      tables = %w[redemptions raw_redemption_feeds dq_issues stg_member_profiles raw_member_profiles] +
               CountryTable.table_names + %w[load_batches]
      conn = ActiveRecord::Base.connection
      conn.execute("TRUNCATE #{tables.map { |t| conn.quote_table_name(t) }.join(', ')} RESTART IDENTITY CASCADE")
    end
  end
end
