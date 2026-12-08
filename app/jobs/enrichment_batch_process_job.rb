# frozen_string_literal: true

class EnrichmentBatchProcessJob < ApplicationJob
  queue_as :enrichment_batch_process_job

  def perform(lines, filename)
    EnrichmentIngest::LineProcessor.process(
      lines,
      filename: filename,
      log_prefix: "EnrichmentBatchProcessJob (#{filename})",
    )
  end
end
