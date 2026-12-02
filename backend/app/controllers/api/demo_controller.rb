module Api
  # Live-demo helpers. Disabled in production unless ENABLE_DEMO_ENDPOINTS=true.
  class DemoController < ApplicationController
    before_action :ensure_enabled

    def reset
      Pipeline::SampleDataLoader.reset!
      head :no_content
    end

    def load_samples
      batches = Pipeline::SampleDataLoader.call(as_of_date: as_of_param)
      render json: batches.map { |b| b.as_json(except: %i[checksum updated_at]) }, status: :created
    end

    private

    def ensure_enabled
      head :not_found unless Rails.configuration.x.demo_endpoints
    end
  end
end
