# frozen_string_literal: true

require "rails_helper"

describe CitationFormatter do
  def record(doi, family, title)
    { "id" => "https://doi.org/#{doi}", "type" => "dataset", "title" => title,
      "author" => [{ "family" => family, "given" => "Ann" }],
      "issued" => { "date-parts" => [[2020]] }, "publisher" => "DataCite" }
  end

  def format(hsh, style: "apa", locale: "en-US", format: "text")
    described_class.bibliography(hsh, id: hsh["id"], style: style, locale: locale, format: format)
  end

  def uncached(hsh, style: "apa", locale: "en-US", format: "text")
    processor = CiteProc::Processor.new(style: style, locale: locale, format: format)
    processor.import([hsh])
    processor.render(:bibliography, id: hsh["id"]).first
  end

  def cached_keys
    Thread.current.thread_variable_get(:citation_processors).to_h.keys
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

  it "uses a separate processor for each locale and format" do
    variants = [{}, { locale: "de-DE" }, { format: "html" }, {}]
    variants.each do |options|
      expect(format(first, **options)).to eq(uncached(first, **options))
    end
    expect(cached_keys.size).to eq(3)
  end

  # This style replaces an author repeated from the previous bibliography entry
  # with "———"; records rendered one after another must not affect each other.
  it "does not carry the previous record over into the next" do
    style = "american-anthropological-association"
    format(first, style: style)
    citation = format(second, style: style)
    expect(citation).to eq(uncached(second, style: style))
    expect(citation).to include("Smith")
  end

  it "does not keep the record on the cached processor, even if rendering fails" do
    format(first)
    processor = Thread.current.thread_variable_get(:citation_processors).values.first
    expect([processor.items, processor.data]).to all(be_empty)
    expect(processor.engine.renderer.state.history.memory).to be_empty

    allow(processor).to receive(:render).and_raise("render failed")
    expect { format(second) }.to raise_error("render failed")
    expect([processor.items, processor.data]).to all(be_empty)
  end

  it "does not grow the cached locale's ordinal table" do
    books = [101, 102, 103].map do |edition|
      record("10.5438/#{edition}", "Smith", "Book").merge("type" => "book", "edition" => edition.to_s)
    end
    format(books.first)
    ordinals = Thread.current.thread_variable_get(:citation_processors).values.first.
      engine.renderer.locale.terms.send(:ordinals)

    expect { books.each { |book| expect(format(book)).to eq(uncached(book)) } }.
      not_to change(ordinals, :size)
  end

  it "does not cache a style given as inline CSL" do
    inline_style = File.read(CSL::Style.extend_path("apa"))
    expect(format(first, style: inline_style)).to eq(uncached(first, style: inline_style))
    expect(cached_keys).to be_empty
  end

  it "raises CSL::ParseError for an unknown style or locale without caching it" do
    format(first)
    expect { format(first, style: "not-a-style") }.to raise_error(CSL::ParseError)
    expect { format(first, locale: "not-a-locale") }.to raise_error(CSL::ParseError)
    expect(cached_keys).to eq([["apa", "en-US", "text"]])
  end

  it "evicts the least recently used processor beyond CACHE_SIZE" do
    styles = %w[apa ieee vancouver harvard-cite-them-right modern-language-association
                chicago-author-date nature elsevier-harvard american-medical-association
                bibtex]
    styles.each { |style| format(first, style: style) }
    format(first, style: "apa")
    format(first, style: "american-chemical-society")

    expect(cached_keys.size).to eq(described_class::CACHE_SIZE)
    expect(cached_keys.map(&:first)).to include("apa")
    expect(cached_keys.map(&:first)).not_to include("ieee")
  end
end
