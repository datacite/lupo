# frozen_string_literal: true

# Renders a formatted citation for one record, reusing CiteProc processors.
#
# Building a processor parses the CSL style and locale, which costs ~220k
# allocations; rendering with an already-built processor costs ~6k. Processors
# are cached per thread, keyed by style/locale/format, keeping the
# CACHE_SIZE most recently used.
class CitationFormatter
  CACHE_SIZE = 10

  # Only styles and locales given by name (e.g. "apa", "en-US") are cached.
  # CiteProc also accepts inline CSL, file paths and URLs; those get a new
  # processor every time, so large documents aren't kept in the cache.
  CACHEABLE_NAME = /\A[\w-]+\z/

  def self.bibliography(citeproc_hsh, id:, style:, locale:, format:)
    processor = processor_for(style, locale, format)
    reset(processor)
    processor.import(Array.wrap(citeproc_hsh))
    processor.render(:bibliography, id: id).first
  ensure
    reset(processor) if processor
  end

  def self.processor_for(style, locale, format)
    unless CACHEABLE_NAME.match?(style.to_s) && CACHEABLE_NAME.match?(locale.to_s)
      return build(style, locale, format)
    end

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

  # Forget the previous record: its item data, the renderer history that
  # styles with subsequent-author-substitute compare against, and the empty
  # lookup entry CSL adds for each number it ordinalizes (e.g. "101st ed.").
  def self.reset(processor)
    processor.items.clear
    processor.data.clear
    renderer = processor.engine.renderer
    renderer.state.history.discard
    renderer.locale.terms.send(:ordinals).delete_if { |_, terms| terms.empty? }
  end

  private_class_method :processor_for, :build, :reset
end
