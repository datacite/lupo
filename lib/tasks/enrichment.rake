# frozen_string_literal: true

namespace :enrichment do
  desc "Create index for enriched dois"
  task create_index: :environment do
    puts EnrichedDoi.create_index(index: ENV["INDEX"], alias: ENV["ALIAS"])
  end

  desc "Delete index for enriched dois"
  task delete_index: :environment do
    puts EnrichedDoi.delete_index(index: ENV["INDEX"])
  end

  desc "Upgrade index for enriched dois"
  task upgrade_index: :environment do
    puts EnrichedDoi.upgrade_index
  end

  desc "Create alias for enriched dois"
  task create_alias: :environment do
    puts EnrichedDoi.create_alias(index: ENV["INDEX"], alias: ENV["ALIAS"])
  end

  desc "Switch index for enriched dois"
  task switch_index: :environment do
    puts EnrichedDoi.switch_index(alias: ENV["ALIAS"], index: ENV["INDEX"])
  end

  desc "Return active index for enriched dois"
  task active_index: :environment do
    puts EnrichedDoi.active_index + " is the active index."
  end

  desc "Create template for enriched dois"
  task create_template: :environment do
    puts EnrichedDoi.create_template
  end

  desc "Process gzipped JSONL objects under an S3 prefix and enqueue batches sized by bytes (256KB message size limit)"
  # Bucket is always ENRICHMENTS_INGESTION_FILES_BUCKET_NAME (enrichments-ingestion-files).
  # PREFIX is the key prefix inside that bucket, e.g. affiliations/2026-09-01/full
  # bundle exec rake enrichment:batch_process_file PREFIX=resource-type-general/2026-10-01/full
  task batch_process_file: :environment do
    bucket = ENV["ENRICHMENTS_INGESTION_FILES_BUCKET_NAME"]
    prefix = ENV["PREFIX"]

    abort("ENRICHMENTS_INGESTION_FILES_BUCKET_NAME is not set") if bucket.blank?
    abort("PREFIX is not set (e.g. affiliations/2026-09-01/full)") if prefix.blank?

    reader = EnrichmentIngest::JsonlS3Reader.new(bucket: bucket, prefix: prefix)

    begin
      reader.each_batch do |lines, object_key|
        puts("Processing batch for file: #{object_key} (#{lines.size} lines)")
        EnrichmentBatchProcessJob.perform_later(lines, object_key)
      end
    rescue ArgumentError => e
      abort(e.message)
    end
  end

  desc "Process DOI text file from S3"
  # Example command: bundle exec rake enrichment:process_doi_file KEY=arxiv_dois.txt
  task process_doi_file: :environment do
    bucket = ENV["ENRICHMENTS_INGESTION_FILES_BUCKET_NAME"]
    key = ENV["KEY"]

    abort("ENRICHMENTS_INGESTION_FILES_BUCKET_NAME is not set") if bucket.blank?
    abort("KEY is not set") if key.blank?

    puts("Begin enriched doi indexing for s3://#{bucket}/#{key}")

    s3 = Aws::S3::Client.new(force_path_style: true)

    buffer = +""
    line_no = 0

    process_doi = lambda do |doi, current_line_no|
      return if doi.empty?

      puts("Processing DOI [#{current_line_no}]: #{doi}")

      source_doi = Doi.includes(:enrichments).find_by(doi: doi, agency: "datacite")

      if source_doi.blank?
        puts("DOI not found in database: #{doi}")
        return
      end

      EnrichedDoiIndexJob.perform_later(doi)
    end

    s3.get_object(bucket: bucket, key: key) do |chunk|
      buffer << chunk

      while (newline_index = buffer.index("\n"))
        raw_line = buffer.slice!(0..newline_index).delete_suffix("\n")
        line_no += 1

        doi = raw_line.strip
        process_doi.call(doi, line_no)
      end
    end

    # Process final line if file does not end with a newline
    tail = buffer.strip
    unless tail.empty?
      line_no += 1
      process_doi.call(tail, line_no)
    end

    puts("Finished indexing enriched dois for s3://#{bucket}/#{key} (lines_seen=#{line_no})")
  end

  desc "Update source_id for filename"
  # Example command: bundle exec rake enrichment:update_source_id FILENAME=arxiv_dois.txt SOURCE_ID=DATACITE.COMET
  task update_source_id: :environment do
    filename = ENV["FILENAME"]
    source_id = ENV["SOURCE_ID"]&.strip&.upcase

    abort("FILENAME is not set") if filename.blank?
    abort("SOURCE_ID is not set") if source_id.blank?

    enrichments = Enrichment.where(filename: filename)
    total = enrichments.count
    updated = 0

    puts("Updating source_id to #{source_id} for #{total} enrichments with filename=#{filename}")

    enrichments.in_batches(of: 10_000) do |batch|
      count = batch.update_all(source_id: source_id)
      updated += count
      puts("Updated #{updated}/#{total} enrichments")
    end

    puts("Finished updating source_id for filename=#{filename} (updated=#{updated})")
  end

  desc "Delete enrichments associated with a given file name"
  # Example command: bundle exec rake enrichment:delete_enrichments_with_filename FILENAME=arxiv_dois.txt
  # Optional: BATCH_SIZE=50000 (default 10000)
  task delete_enrichments_with_filename: :environment do
    filename = ENV["FILENAME"]
    batch_size = (ENV["BATCH_SIZE"].presence || 10_000).to_i

    abort("FILENAME is not set") if filename.blank?
    abort("BATCH_SIZE must be > 0") if batch_size <= 0

    deleted = 0

    # DELETE … WHERE filename = ? LIMIT n.
    #
    # Why not in_batches + delete_all? That yields
    #   DELETE … WHERE filename = ? AND id IN (…)
    # With tens of millions of rows on one filename, MySQL can pick the
    # filename index and scan huge ranges each batch — slower than destroy_all,
    # which issues per-row DELETE … WHERE id = ? (primary key lookups).
    #
    # LIMIT deletes walk the filename index and stop after n rows.
    loop do
      count = Enrichment.where(filename: filename).limit(batch_size).delete_all
      break if count.zero?

      deleted += count
      puts("Deleted #{deleted} enrichments for filename=#{filename}")
    end

    puts("Finished deleting enrichments for filename=#{filename} (deleted=#{deleted})")
  end
end
