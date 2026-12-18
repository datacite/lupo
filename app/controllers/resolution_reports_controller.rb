class ResolutionReportsController < ApplicationController
  include ActionController::MimeResponds
  include Countable

  before_action :set_resolution_report, only: %i[show update destroy]

   def index
    page = page_from_params(params)

    base_scope = ResolutionReport.all
    base_scope = base_scope.where(prefix: params[:prefix]) if params[:prefix].present?

    total = base_scope.count
    total_for_pages = page[:cursor].nil? ? [total.to_f, 10_000].min : total.to_f
    total_pages = page[:size].positive? ? (total_for_pages / page[:size]).ceil : 0

    records = base_scope.order(period: :desc, prefix: :asc, id: :asc).limit(page[:size])

    current_page = page[:number] || 1

    if page[:cursor].present?
      if page[:cursor] != "1" && page[:cursor] != ["1"]
        raw_cursor = params.dig(:page, :cursor)
        decoded = JSON.parse(Base64.urlsafe_decode64(raw_cursor))
        period = decoded["period"]
        prefix = decoded["prefix"]
        id = decoded["id"]
        current_page = decoded["page"].to_i if decoded["page"].present?

        records = records.where(
          "(period < ?) OR (period = ? AND prefix > ?) OR (period = ? AND prefix = ? AND id > ?)",
          period, period, prefix, period, prefix, id
        )
      end
    else
      records = records.offset((current_page - 1) * page[:size])
    end

    @resolution_reports = records

    respond_to do |format|
      format.json do
        options = {
          meta: {
            total: total,
            "totalPages" => total_pages,
            page: current_page,
          }.compact,
          links: {
            self: request.original_url,
            next: if @resolution_reports.size < page[:size]
                    nil
                  else
                    request.base_url + "/resolution-reports?" + {
                      "prefix" => params[:prefix].presence,
                      "page[cursor]" => page[:cursor] ? make_cursor_1(@resolution_reports, current_page + 1) : nil,
                      "page[number]" => page[:cursor].nil? ? current_page + 1 : nil,
                      "page[size]" => page[:size],
                    }.compact.to_query
                  end,
          }.compact
        }
        render json: ResolutionReportSerializer.new(@resolution_reports, options).serializable_hash
      end
    end
  end

  def show
    resolution_report = ResolutionReport.find_by(id: params[:id])

    fail ActiveRecord::RecordNotFound if resolution_report.blank?

    s3_object = S3_CLIENT.get_object(
      bucket: resolution_report.s3_bucket,
      key: resolution_report.s3_key
    )

    file_content = JSON.parse(s3_object.body.read)

    render json: {
      data: {
        id: resolution_report.id.to_s,
        type: "resolution-reports",
        attributes: file_content
      }
    }
  rescue Aws::S3::Errors::NoSuchKey
    render json: { error: "Resolution report file not found" }, status: :not_found
  rescue JSON::ParserError => e
    Rails.logger.error("Invalid JSON in S3 object #{resolution_report&.s3_key}: #{e.message}")
    render json: { error: "Resolution report file is malformed" }, status: :unprocessable_entity
  end

  private
    def set_resolution_report
      @resolution_report = ResolutionReport.find(params.require(:id))
    end

    def resolution_report_params
      params.expect(resolution_report: [
        :period,
        :prefix,
        :total_attempted_resolutions,
        :successful_resolutions,
        :failed_resolutions,
        :total_unique_dois,
        :unique_doi_successes,
        :unique_doi_failures,
      ])
    end

    def make_cursor_1(results, next_page)
      last_record = results.to_a.last
      return nil unless last_record

      payload = {
        period: last_record.period,
        prefix: last_record.prefix,
        id: last_record.id,
        page: next_page
      }

      Base64.urlsafe_encode64(payload.to_json, padding: false)
    end
end
