module Api
  # One member: current profile (from whichever country table holds them),
  # full staging history (every record, why it won or lost), DQ issues and
  # redemptions joined on member_id.
  class MembersController < ApplicationController
    def show
      key = params[:key]
      current = CountryTable.find_current(key)
      history = StagedMember.where(member_key: key).history_order.includes(:load_batch)
      raise ActiveRecord::RecordNotFound, "Member #{key} not found" if current.nil? && history.empty?

      member_id = current&.fetch("member_id") || history.first&.member_id
      redemptions = member_id ? Redemption.where(member_id: member_id).order(txn_date: :desc) : Redemption.none

      render json: {
        member_key: key,
        current: current,
        history: history.map { |h| h.as_json.merge("file_name" => h.load_batch.file_name) },
        issues: DqIssue.where(record_key: key).order(:load_batch_id, :line_no),
        redemptions: redemptions,
        redemption_totals: redemptions.unscope(:order).group(:status).sum(:miles_redeemed)
      }
    end
  end
end
