# Country reference rows (also inserted by the migration; this keeps them in
# sync with Skypoints::Countries when the schema is loaded from schema.rb).
Skypoints::Countries::ALL.each do |c|
  Country.upsert({ code: c.code, name: c.name, table_name: c.table_name, aliases: c.aliases }, unique_by: :code)
end
