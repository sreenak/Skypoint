module Api
  class RedemptionsController < ApplicationController
    def index
      scope = Redemption.order(txn_date: :desc, txn_id: :asc)
      scope = scope.where(member_id: params[:member_id]) if params[:member_id].present?
      scope = scope.where(status: params[:status].upcase) if params[:status].present?

      known = CountryTable.existing_member_ids(scope.unscope(:order).distinct.pluck(:member_id))
      rows = scope.limit(limit_param(default: 200)).offset(offset_param).map do |r|
        r.as_json.merge("member_known" => known.include?(r.member_id))
      end
      render json: { total: scope.count, redemptions: rows }
    end
  end
end
