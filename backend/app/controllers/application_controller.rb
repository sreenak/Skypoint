class ApplicationController < ActionController::API
  rescue_from ActiveRecord::RecordNotFound do |e|
    render json: { error: e.message }, status: :not_found
  end

  rescue_from ActionController::ParameterMissing, ArgumentError, Date::Error do |e|
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def limit_param(default: 50, max: 500)
    params.fetch(:limit, default).to_i.clamp(1, max)
  end

  def offset_param
    [params.fetch(:offset, 0).to_i, 0].max
  end

  def as_of_param
    params[:as_of_date].present? ? Date.iso8601(params[:as_of_date]) : Date.current
  end
end
