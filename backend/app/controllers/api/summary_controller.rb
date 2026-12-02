module Api
  # Dashboard numbers: what landed, what was rejected and why, where members live.
  class SummaryController < ApplicationController
    def show
      render json: {
        batches: LoadBatch.group(:feed_type, :status).count.map { |(f, s), n| { feed_type: f, status: s, count: n } },
        staging_status: StagedMember.group(:dq_status).count,
        countries: CountryTable.counts,
        redemptions: {
          count: Redemption.count,
          miles_by_status: Redemption.group(:status).sum(:miles_redeemed)
        },
        top_rules: DqIssue.group(:rule_code, :severity).order(Arel.sql("COUNT(*) DESC")).limit(15).count
                          .map { |(rule, sev), n| { rule_code: rule, severity: sev, count: n } },
        invariants: { members_in_multiple_country_tables: CountryTable.duplicate_member_keys }
      }
    end
  end
end
