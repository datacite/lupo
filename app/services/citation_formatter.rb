# frozen_string_literal: true

# Renders a formatted citation for one record, reusing CiteProc processors.
#
# Building a processor parses the CSL style and locale, which costs ~220k
# allocations; rendering with an already-built processor costs ~6k. Processors
# are cached per thread, keyed by style/locale/format, keeping the
# CACHE_SIZE most recently used.
class CitationFormatter
  CACHE_SIZE = 10

  def self.bibliography(citeproc_hsh, id:, style:, locale:, format:)
    processor = processor_for(style, locale, format)
    reset(processor)
    processor.import(Array.wrap(citeproc_hsh))
    processor.render(:bibliography, id: id).first
  ensure
    reset(processor) if processor
  end

  def self.processor_for(style, locale, format)
    cache = Thread.current.thread_variable_get(:citation_processors) ||
      Thread.current.thread_variable_set(:citation_processors, {})
    key = [style, locale, format]

    # Delete and re-insert so the hash stays ordered least to most recently used.
    processor = cache.delete(key) || build(style, locale, format)
    cache[key] = processor
    cache.shift if cache.size > CACHE_SIZE
    processor
  end

  # Builds the engine eagerly so an unknown style or locale raises
  # CSL::ParseError here, before the processor is cached.
  def self.build(style, locale, format)
    processor = CiteProc::Processor.new(style: style, locale: locale, format: format)
    processor.engine
    processor
  end

  # Forget the previous record: its item data, and the renderer history that
  # styles with subsequent-author-substitute compare against.
  def self.reset(processor)
    processor.items.clear
    processor.data.clear
    processor.engine.renderer.state.history.discard
  end

  private_class_method :processor_for, :build, :reset
end
