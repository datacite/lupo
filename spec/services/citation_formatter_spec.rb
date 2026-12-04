# frozen_string_literal: true

require "rails_helper"

describe CitationFormatter do
  def record(doi, family, title)
    { "id" => "https://doi.org/#{doi}", "type" => "dataset", "title" => title,
      "author" => [{ "family" => family, "given" => "Ann" }],
      "issued" => { "date-parts" => [[2020]] }, "publisher" => "DataCite" }
  end

  def format(hsh, style: "apa")
    described_class.bibliography(hsh, id: hsh["id"], style: style, locale: "en-US", format: "text")
  end

  def uncached(hsh, style: "apa")
    processor = CiteProc::Processor.new(style: style, locale: "en-US", format: "text")
    processor.import([hsh])
    processor.render(:bibliography, id: hsh["id"]).first
  end

  let(:first) { record("10.5438/first", "Smith", "First") }
  let(:second) { record("10.5438/second", "Smith", "Second") }

  before { Thread.current.thread_variable_set(:citation_processors, nil) }

  it "reuses the processor for the same style, locale and format" do
    format(first)
    expect(CiteProc::Processor).not_to receive(:new)
    format(second)
  end

  it "renders the same citations as a new processor" do
    [first, second, first].each do |hsh|
      expect(format(hsh)).to eq(uncached(hsh))
    end
  end

  # This style replaces an author repeated from the previous bibliography entry
  # with "———"; records rendered one after another must not affect each other.
  it "does not carry the previous record over into the next" do
    style = "american-anthropological-association"
    format(first, style: style)
    expect(format(second, style: style)).to eq(uncached(second, style: style))
    expect(format(second, style: style)).to include("Smith")
  end

  it "raises CSL::ParseError for an unknown style without caching it" do
    expect { format(first, style: "not-a-style") }.to raise_error(CSL::ParseError)
    expect(Thread.current.thread_variable_get(:citation_processors).to_h.keys).
      not_to include(["not-a-style", "en-US", "text"])
  end

  it "keeps at most CACHE_SIZE processors" do
    styles = %w[apa ieee vancouver harvard-cite-them-right modern-language-association
                chicago-author-date nature elsevier-harvard american-medical-association
                bibtex american-chemical-society]
    styles.each { |style| format(first, style: style) }
    expect(Thread.current.thread_variable_get(:citation_processors).size).
      to eq(described_class::CACHE_SIZE)
  end
end
