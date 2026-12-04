# frozen_string_literal: true

module EnrichmentIngest
  # Parses JSONL enrichment lines, dry-run validates them against the DOI, and
  # persists enrichment rows. Actual application to the enriched DOI happens later
  # via a separate job over enrichments with processed = false.
  class LineProcessor
    include ErrorSerializable

    THREADS = 5

    def self.process(lines, filename:, log_prefix: nil)
      new.process(lines, filename: filename, log_prefix: log_prefix)
    end

    def process(lines, filename:, log_prefix: nil)
      prefix = log_prefix.presence || "EnrichmentIngest::LineProcessor (#{filename})"

      Parallel.each(lines, in_threads: THREADS) do |line|
        # with_connection ensures the connection is explicitly checked out and returned to the pool after
        # each iteration, preventing connection pool exhaustion.
        ActiveRecord::Base.connection_pool.with_connection do
          process_line(line, filename: filename, log_prefix: prefix)
        end
      end
    end

    private
      def process_line(line, filename:, log_prefix:)
        begin
          parsed_line = JSON.parse(line)
        rescue JSON::ParserError => e
          Rails.logger.error("#{log_prefix}: Failed to parse line: #{e.message}")
          return
        end

        content_key = parsed_line["contentKey"]
        event = parsed_line["event"]
        existing = content_key.present? ? Enrichment.find_by(content_key: content_key) : nil

        # Batch (no event) and asserted: idempotent create — skip if we already have this key.
        if existing && (event.blank? || event == "asserted")
          Rails.logger.info("#{log_prefix}: Skipping existing enrichment for content_key=#{content_key} (event=#{event}) because it already exists")
          return
        end

        # superseded / retracted require an existing row keyed by content_key.
        if %w[superseded retracted].include?(event) && existing.nil?
          Rails.logger.error("#{log_prefix}: No enrichment found for content_key=#{content_key} (event=#{event})")
          return
        end

        # We only create/update enrichments for DOIs that exist and which have an agency of 'datacite'.
        uid = parsed_line["doi"]&.upcase
        doi = Doi.find_by(doi: uid, agency: "datacite")

        if doi.blank?
          Rails.logger.error("#{log_prefix}: Doi #{uid} does not exist")
          return
        end

        attributes = enrichment_attributes(parsed_line, filename: filename, doi: uid, content_key: content_key)

        enrichment = if existing
          existing.assign_attributes(attributes)
          existing
        else
          Enrichment.new(attributes)
        end

        if enrichment.invalid?
          errors = enrichment.errors.full_messages.join(";")
          Rails.logger.error("#{log_prefix}: Failed to save enrichment for DOI #{uid}: #{errors}")
          return
        end

        # Retracted rows are stored for history; they are not applied later, so skip the dry-run.
        # For all other events, only persist if the enrichment can be applied and the DOI stays valid.
        if event != "retracted" && !enrichment_applicable?(doi, enrichment, log_prefix: log_prefix)
          return
        end

        unless enrichment.save
          errors = enrichment.errors.full_messages.join(";")
          Rails.logger.error("#{log_prefix}: Failed to save enrichment for DOI #{uid}: #{errors}")
        end
      end

      # Dry-run only: mutates an in-memory DOI (not persisted) to verify the enrichment
      # can be applied and that the resulting metadata remains valid.
      def enrichment_applicable?(doi, enrichment, log_prefix:)
        prepare_doi_for_validation(doi)

        begin
          doi.apply_enrichment(enrichment)
        rescue ArgumentError => e
          Rails.logger.error("#{log_prefix}: Enrichment cannot be applied for DOI #{enrichment.doi}: #{e.message}")
          return false
        end

        if doi.invalid?
          errors = serialize_errors(doi.errors, uid: enrichment.doi)
          Rails.logger.error("#{log_prefix}: Enrichment would produce invalid metadata for DOI #{enrichment.doi}: #{errors}")
          return false
        end

        true
      end

      def enrichment_attributes(parsed_line, filename:, doi:, content_key:)
        {
          filename: filename,
          doi: doi,
          source_id: parsed_line["sourceId"]&.upcase,
          field: parsed_line["field"],
          action: parsed_line["action"],
          original_value: parsed_line["originalValue"],
          enriched_value: parsed_line["enrichedValue"],
          content_key: content_key,
          event: parsed_line["event"],
        }
      end

      def prepare_doi_for_validation(doi)
        # only_validate: validation functions as expected when not persisting the record.
        doi.only_validate = true
        doi.regenerate = true
        doi.skip_url_validation = true
        doi.skip_schema_version_validation = false
        doi.schema_version = "http://datacite.org/schema/kernel-4"
      end
  end
end
