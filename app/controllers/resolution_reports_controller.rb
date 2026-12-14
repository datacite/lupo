class ResolutionReportsController < ApplicationController
  include ActionController::MimeResponds
  include Countable

  before_action :set_resolution_report, only: %i[show update destroy]

  def index
    page_params = page_from_params(params)

    params[:sort] == "asc" ? :asc : :desc

    page = [page_params[:number].to_i, 1].max # Prevent negative offsets
    page_size = page_params[:size].to_i

    # Represents all records in the table
    base_scope = ResolutionReport.all

    total_count = base_scope.count
    total_pages = (total_count.to_f / page_size).ceil

    records = base_scope
      .order(:id)
      .limit(page_size)
      .offset((page - 1) * page_size)

    @resolution_reports = records
    respond_to do |format|
      format.json do
        options = {}

        options[:meta] = {
          total: total_count,
          "totalPages" => total_pages,
          page: page,
        }.compact

        options[:links] = {
          self: request.original_url,
          next:
            if @resolution_reports.blank? || page == total_pages
              nil
            else
              request.base_url + "/resolution-reports?" +
                {
                  "page[number]" => page + 1,
                  "page[size]" => page_size,

                }.compact.
                to_query
            end,
        }.compact

        render json: ResolutionReportSerializer.new(@resolution_reports, options).serializable_hash
      end
    end
  end

  def show
    resolution_report = ResolutionReport.find_by(id: params[:id])

    fail ActiveRecord::RecordNotFound if resolution_report.blank?

    render json: ResolutionReportSerializer.new(resolution_report).serializable_hash
  end

  def create
    report = ResolutionReport.new(resolution_report_params)

    if report.save
      render json: ResolutionReportSerializer.new(report).serializable_hash, status: :created
    else
      render json: { errors: report.errors }, status: :unprocessable_entity
    end
  end

  def update
    if @resolution_report.update(resolution_report_params)
      render json: ResolutionReportSerializer.new(@resolution_report).serializable_hash
    else
      render json: { errors: @resolution_report.errors }, status: :unprocessable_entity
    end
  end

  def destroy
    @resolution_report.destroy!
    head :no_content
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
end
