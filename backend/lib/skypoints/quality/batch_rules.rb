# frozen_string_literal: true

module Skypoints
  module Quality
    # Rules that need the whole batch: key uniqueness, name collisions and
    # member-id shape relative to the rest of the file.
    module BatchRules
      module_function

      def call(staged_records)
        duplicate_keys(staged_records)
        duplicate_names(staged_records)
        member_id_format(staged_records)
        staged_records
      end

      # Identical copies: keep the first, flag the rest (WARN -> status DUPLICATE).
      # Same key with different content in ONE file: no way to know which copy
      # is right, so every copy is rejected.
      def duplicate_keys(records)
        records.select(&:member_key).group_by(&:member_key).each_value do |group|
          next if group.size < 2

          if group.map(&:row_hash).uniq.size == 1
            group.drop(1).each do |r|
              r.issues << issue_for(r, WARN, "DUPLICATE_KEY_IN_BATCH",
                                    "Identical duplicate of line #{group.first.line_no} — first copy kept", :member_key)
            end
          else
            lines = group.map(&:line_no).join(", ")
            group.each do |r|
              r.issues << issue_for(r, ERROR, "DUPLICATE_KEY_IN_BATCH",
                                    "Key appears on lines #{lines} with conflicting values", :member_key)
            end
          end
        end
      end

      # The spec marks Member Name as the key column; report when that "key"
      # is shared by different member ids so the spec issue stays visible.
      def duplicate_names(records)
        with_ids = records.select { |r| r.member_name && r.member_id }
        with_ids.group_by { |r| r.member_name.upcase }.each_value do |group|
          next if group.map(&:member_id).uniq.size < 2

          group.each do |r|
            r.issues << issue_for(r, WARN, "DUPLICATE_NAME",
                                  "Name #{r.member_name} is used by member ids #{group.map(&:member_id).uniq.join(', ')}",
                                  :member_name, r.member_name)
          end
        end
      end

      # Member ids should be digits of a consistent length; 22345 / 2256 next to
      # 223457 suggests truncation upstream.
      def member_id_format(records)
        ids = records.filter_map(&:member_id)
        return if ids.empty?

        dominant = ids.map(&:length).tally.max_by { |len, count| [count, len] }.first
        records.each do |r|
          id = r.member_id
          next if id.nil? || (id.match?(/\A\d+\z/) && id.length == dominant)

          r.issues << issue_for(r, WARN, "MEMBER_ID_FORMAT",
                                "Member ID #{id} is not #{dominant} digits like the rest of the file — possible truncation",
                                :member_id, id)
        end
      end

      def issue_for(record, severity, rule, message, column, value = nil)
        Issue.new(rule_code: rule, severity: severity, message: message, line_no: record.line_no,
                  record_key: record.member_key, column_name: column.to_s, column_value: value)
      end
    end
  end
end
