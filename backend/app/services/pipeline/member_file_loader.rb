require "digest"

module Pipeline
  # Loads one member-profile file end to end:
  #   register batch -> parse (any supported source) -> RAW landing
  #   -> STAGING (typed + Age + Stale_Member + dq_status) -> DQ issues
  #   -> country split (latest record wins)
  #
  # Domain logic lives in lib/skypoints (pure Ruby); this class only persists
  # and orchestrates. Rows are written with insert_all in slices.
  class MemberFileLoader
    class DuplicateFile < StandardError
      attr_reader :existing_batch

      def initialize(existing_batch)
        @existing_batch = existing_batch
        super("#{existing_batch.file_name} was already loaded as batch #{existing_batch.id}")
      end
    end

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
      raise DuplicateFile, existing if existing

      batch = create_batch
      begin
        result = Skypoints::MemberBatch.process(@content, as_of_date: @as_of)
      rescue Skypoints::UnknownSourceFormat => e
        batch.update!(status: "FAILED", error_message: e.message, completed_at: Time.current)
        return batch
      end

      ActiveRecord::Base.transaction do
        land(batch, result)
        stage(batch, result)
        record_issues(batch, result.all_issues)
        split = CountrySplitter.call(batch)
        finish(batch, result, split)
      end
      batch
    rescue DuplicateFile
      raise
    rescue StandardError => e
      batch&.update_columns(status: "FAILED", error_message: e.message.truncate(2000), completed_at: Time.current)
      raise
    end

    private

    def create_batch
      info = Skypoints::FileName.parse(@file_name)
      LoadBatch.create!(
        feed_type: "MEMBER_PROFILE",
        file_name: @file_name,
        # Spec-compliant files carry their business date; legacy extracts
        # don't, so the run date stands in for "when we received it".
        file_date: info.file_date || @as_of,
        checksum: @checksum,
        as_of_date: @as_of,
        status: "RECEIVED"
      )
    end

    def land(batch, result)
      now = Time.current
      rows = result.landed_records.map do |r|
        r.to_h.merge(load_batch_id: batch.id, created_at: now)
      end
      rows.each_slice(SLICE) { |slice| RawMemberProfile.insert_all!(slice) }
      batch.update!(source_system: result.source_system, landed_rows: rows.size)
    end

    def stage(batch, result)
      now = Time.current
      rows = result.staged_records.map do |s|
        s.to_row.merge(load_batch_id: batch.id, file_date: batch.file_date, created_at: now)
      end
      rows.each_slice(SLICE) { |slice| StagedMember.insert_all!(slice) }
    end

    def record_issues(batch, issues)
      now = Time.current
      rows = issues.map do |i|
        i.to_h.merge(load_batch_id: batch.id, feed_type: batch.feed_type,
                     column_value: i.column_value&.to_s&.truncate(1000), created_at: now)
      end
      rows.each_slice(SLICE) { |slice| DqIssue.insert_all!(slice) }
    end

    def finish(batch, result, split)
      counts = result.status_counts
      staged = StagedMember.where(load_batch_id: batch.id).count
      batch.update!(
        status: "LOADED",
        staged_rows: staged,
        valid_rows: counts.fetch("VALID", 0),
        warning_rows: counts.fetch("WARN", 0),
        duplicate_rows: counts.fetch("DUPLICATE", 0),
        rejected_rows: counts.fetch("REJECTED", 0),
        loaded_target_rows: split.winners,
        moved_members: split.moved,
        completed_at: Time.current
      )
      return if staged == batch.landed_rows

      # Row-count reconciliation: landing and staging must agree.
      raise "Reconciliation failed: landed #{batch.landed_rows}, staged #{staged}"
    end
  end
end
