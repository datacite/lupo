# frozen_string_literal: true

class EnrichmentDiffIngestJob < ApplicationJob
  include ErrorSerializable

  queue_as :enrichment_diff_ingest_job

  def perform(date, filename)
    puts("EnrichmentDiffIngestJob running for date: #{date}")
    puts("EnrichmentDiffIngestJob running for filename: #{filename}")
  end
end
