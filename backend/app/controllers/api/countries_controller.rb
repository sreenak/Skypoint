module Api
  # Per-country target tables.
  class CountriesController < ApplicationController
    def index
      counts = CountryTable.counts
      render json: Skypoints::Countries::ALL.map { |c|
        { code: c.code, name: c.name, table_name: c.table_name, aliases: c.aliases }.merge(counts.fetch(c.code))
      }
    end

    def show
      model = CountryTable.model_for(params[:id])
      scope = model.order(:member_name, :member_key)
      if params[:q].present?
        term = "%#{ActiveRecord::Base.sanitize_sql_like(params[:q])}%"
        scope = scope.where("member_name ILIKE :t OR member_id ILIKE :t", t: term)
      end
      scope = scope.where(stale_member: ActiveModel::Type::Boolean.new.cast(params[:stale])) if params[:stale].present?

      render json: { country: params[:id].upcase, table_name: model.table_name, total: scope.count,
                     members: scope.limit(limit_param).offset(offset_param).as_json }
    end
  end
end
