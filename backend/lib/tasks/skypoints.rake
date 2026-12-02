namespace :skypoints do
  desc "Load one file: bin/rails 'skypoints:load[path/to/file,2024-01-20]' (as_of_date optional)"
  task :load, %i[path as_of_date] => :environment do |_, args|
    path = args.fetch(:path)
    as_of = args[:as_of_date] ? Date.iso8601(args[:as_of_date]) : Date.current
    batch = Pipeline::Dispatcher.call(file_name: File.basename(path), content: File.read(path), as_of_date: as_of)
    puts batch.attributes.slice("id", "feed_type", "source_system", "status", "landed_rows", "valid_rows",
                                "warning_rows", "duplicate_rows", "rejected_rows", "loaded_target_rows",
                                "moved_members").to_json
  rescue Pipeline::MemberFileLoader::DuplicateFile => e
    abort e.message
  end

  desc "Reset pipeline tables and load all sample_data in demo order"
  task demo: :environment do
    Pipeline::SampleDataLoader.reset!
    Pipeline::SampleDataLoader.call.each do |b|
      puts format("%-42s %-15s %-7s valid=%d warn=%d dup=%d rejected=%d target=%d moved=%d",
                  b.file_name, b.source_system, b.status, b.valid_rows, b.warning_rows, b.duplicate_rows,
                  b.rejected_rows, b.loaded_target_rows, b.moved_members)
    end
    puts "Country tables: #{CountryTable.counts.to_json}"
    dupes = CountryTable.duplicate_member_keys
    puts dupes.empty? ? "Invariant OK: every member is in exactly one country table" : "INVARIANT BROKEN: #{dupes}"
  end
end
