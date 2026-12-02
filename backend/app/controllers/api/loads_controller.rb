module Api
  # Inbound files: upload (any supported format) and batch history.
  class LoadsController < ApplicationController
    def index
      render json: LoadBatch.recent_first.limit(limit_param).offset(offset_param).map { |b| batch_json(b) }
    end

    def show
      batch = LoadBatch.find(params[:id])
      render json: batch_json(batch).merge(issue_summary: batch.issue_summary)
    end

    # multipart: file=<upload>, as_of_date=YYYY-MM-DD (optional)
    def create
      upload = params.require(:file)
      if upload.size > Rails.configuration.x.max_upload_bytes
        return render json: { error: "File too large for the demo API" }, status: :content_too_large
      end

      batch = Pipeline::Dispatcher.call(file_name: upload.original_filename, content: upload.read,
                                        as_of_date: as_of_param)
      status = batch.status == "FAILED" ? :unprocessable_entity : :created
      render json: batch_json(batch).merge(issue_summary: batch.issue_summary), status: status
    rescue Pipeline::MemberFileLoader::DuplicateFile => e
      render json: { error: e.message, existing_batch_id: e.existing_batch.id }, status: :conflict
    end

    private

    def batch_json(b)
      b.as_json(except: %i[checksum updated_at])
    end
  end
end
