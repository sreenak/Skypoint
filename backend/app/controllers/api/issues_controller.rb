module Api
  class IssuesController < ApplicationController
    def index
      scope = DqIssue.order(:load_batch_id, :line_no, :id)
      scope = scope.where(load_batch_id: params[:load_batch_id]) if params[:load_batch_id].present?
      scope = scope.where(severity: params[:severity]) if params[:severity].present?
      scope = scope.where(rule_code: params[:rule_code]) if params[:rule_code].present?
      scope = scope.where(record_key: params[:record_key]) if params[:record_key].present?

      render json: {
        total: scope.count,
        issues: scope.limit(limit_param(default: 200, max: 1000)).offset(offset_param)
                     .includes(:load_batch)
                     .map { |i| i.as_json.merge("file_name" => i.load_batch.file_name) }
      }
    end
  end
end
