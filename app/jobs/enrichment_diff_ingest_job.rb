# frozen_string_literal: true

class EnrichmentDiffIngestJob < ApplicationJob
  queue_as :enrichment_diff_ingest_job

  def perform(date, file_type)
    bucket = ENV.fetch("ENRICHMENTS_INGESTION_FILES_BUCKET_NAME")
    prefix = "#{file_type}/#{date}/diff/enrichments"

    reader = EnrichmentIngest::JsonlS3Reader.new(bucket: bucket, prefix: prefix)

    reader.each_batch do |lines, object_key|
      EnrichmentIngest::LineProcessor.process(
        lines,
        filename: object_key,
        log_prefix: "EnrichmentDiffIngestJob (#{object_key})",
      )
    end
  end
end
