# frozen_string_literal: true

require "rails_helper"

RSpec.describe EnrichmentIngest::LineProcessor, type: :service, prefix_pool_size: 1 do
  let(:filename) { "affiliations/2026-11-01/diff/enrichments/part-000.jsonl.gz" }
  let(:content_key) { "d25b330b1b3b9e94f9b2984c6a617584" }
  let(:source_id) { "10.82461/q6gh-3c48" }

  let(:provider) { create(:provider) }
  let(:client) { create(:client, provider: provider) }

  let(:creators) do
    [
      {
        "name" => "Arslan, M.",
        "givenName" => "M.",
        "familyName" => "Arslan",
        "affiliation" => [],
      },
      {
        "name" => "Asker, E.",
        "nameType" => "Personal",
        "givenName" => "E.",
        "familyName" => "Asker",
        "affiliation" => [],
      },
    ]
  end

  let(:doi) { create(:doi, client: client, agency: "datacite", creators: creators) }

  let(:original_value) do
    {
      "name" => "Arslan, M.",
      "givenName" => "M.",
      "familyName" => "Arslan",
      "affiliation" => [],
    }
  end

  let(:enriched_value) do
    {
      "name" => "Arslan, M.",
      "nameType" => "Personal",
      "givenName" => "M.",
      "familyName" => "Arslan",
      "nameIdentifiers" => [],
      "affiliation" => [
        {
          "name" => "DataCite",
          "affiliationIdentifier" => "https://ror.org/04wxnsj81",
          "affiliationIdentifierScheme" => "ROR",
          "schemeUri" => "https://ror.org",
        },
      ],
    }
  end

  let(:line_payload) do
    {
      "doi" => doi.doi,
      "action" => "updateChild",
      "field" => "creators",
      "originalValue" => original_value,
      "enrichedValue" => enriched_value,
      "sourceId" => source_id,
      "contentKey" => content_key,
    }
  end

  def process_payload(payload)
    described_class.process(
      [JSON.generate(payload)],
      filename: filename,
      log_prefix: "LineProcessorSpec",
    )
  end

  before do
    # Run inline so specs don't depend on Parallel's thread pool / AR connections.
    allow(Parallel).to receive(:each) do |enumerable, **_opts, &block|
      enumerable.each(&block)
    end
  end

  describe ".process" do
    context "with a batch line (no event)" do
      it "creates an enrichment when content_key is new" do
        expect { process_payload(line_payload) }.to change(Enrichment, :count).by(1)

        enrichment = Enrichment.find_by(content_key: content_key)
        expect(enrichment).to have_attributes(
          doi: doi.doi.upcase,
          field: "creators",
          action: "updateChild",
          filename: filename,
          event: nil,
        )
        expect(enrichment.source_id).to eq(source_id.upcase)
      end

      it "skips create when content_key already exists" do
        create(
          :enrichment,
          doi: doi.doi,
          doi_record: doi,
          content_key: content_key,
          original_value: original_value,
          enriched_value: enriched_value,
        )

        expect { process_payload(line_payload) }.not_to change(Enrichment, :count)
      end
    end

    context "with event asserted" do
      it "creates an enrichment when content_key is new" do
        expect { process_payload(line_payload.merge("event" => "asserted")) }
          .to change(Enrichment, :count).by(1)

        expect(Enrichment.find_by(content_key: content_key).event).to eq("asserted")
      end

      it "skips create when content_key already exists" do
        create(
          :enrichment,
          doi: doi.doi,
          doi_record: doi,
          content_key: content_key,
          event: "asserted",
          original_value: original_value,
          enriched_value: enriched_value,
        )

        expect { process_payload(line_payload.merge("event" => "asserted")) }
          .not_to change(Enrichment, :count)
      end
    end

    context "with event superseded" do
      let!(:existing) do
        create(
          :enrichment,
          doi: doi.doi,
          doi_record: doi,
          content_key: content_key,
          event: "asserted",
          original_value: original_value,
          enriched_value: original_value,
          filename: "old-file.jsonl.gz",
        )
      end

      it "updates the existing enrichment in place" do
        expect { process_payload(line_payload.merge("event" => "superseded")) }
          .not_to change(Enrichment, :count)

        existing.reload
        expect(existing.event).to eq("superseded")
        expect(existing.enriched_value).to eq(enriched_value)
        expect(existing.filename).to eq(filename)
      end

      it "does nothing when no enrichment exists for content_key" do
        existing.destroy!

        expect { process_payload(line_payload.merge("event" => "superseded")) }
          .not_to change(Enrichment, :count)
      end
    end

    context "with event retracted" do
      let!(:existing) do
        create(
          :enrichment,
          doi: doi.doi,
          doi_record: doi,
          content_key: content_key,
          event: "asserted",
          original_value: original_value,
          enriched_value: enriched_value,
        )
      end

      it "updates the existing enrichment without dry-run apply" do
        expect_any_instance_of(Doi).not_to receive(:apply_enrichment)

        expect { process_payload(line_payload.merge("event" => "retracted")) }
          .not_to change(Enrichment, :count)

        expect(existing.reload.event).to eq("retracted")
      end

      it "does nothing when no enrichment exists for content_key" do
        existing.destroy!

        expect { process_payload(line_payload.merge("event" => "retracted")) }
          .not_to change(Enrichment, :count)
      end
    end

    context "when dry-run validation fails" do
      it "does not create an enrichment if original_value does not match" do
        bad_payload = line_payload.merge(
          "originalValue" => original_value.merge("name" => "Someone Else"),
          "event" => "asserted",
        )

        expect { process_payload(bad_payload) }.not_to change(Enrichment, :count)
      end
    end

    context "when the DOI is missing or not datacite" do
      it "does not create an enrichment" do
        payload = {
          "doi" => "10.99999/does-not-exist",
          "action" => "updateChild",
          "field" => "creators",
          "originalValue" => original_value,
          "enrichedValue" => enriched_value,
          "sourceId" => source_id,
          "contentKey" => content_key,
          "event" => "asserted",
        }

        expect { process_payload(payload) }.not_to change(Enrichment, :count)
      end
    end

    context "with invalid JSON" do
      it "skips the line" do
        expect {
          described_class.process(["not-json"], filename: filename)
        }.not_to change(Enrichment, :count)
      end
    end
  end
end
