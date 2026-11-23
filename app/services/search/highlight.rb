# frozen_string_literal: true

module Search
  # Search-hit marking. ts_headline picks the snippet fragment; what gets
  # marked is decided by one Highlight::Phrase (the query phrase as a
  # whole-word pattern), shared by snippets, titles and opened documents.
  # Substring queries mark the literal text.
  module Highlight
    START = "\u0001"
    STOP = "\u0002"
    # One short fragment around the first hit; callers keep only its line.
    SNIPPET_OPTIONS = "StartSel=#{START}, StopSel=#{STOP}, MaxFragments=1, MaxWords=20, MinWords=8, " \
                      'ShortWord=0, FragmentDelimiter= … '.freeze
    SNIPPET_CHARS = 120
    WORD = /[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/

    # Escapes the text, then turns the markers into <mark> tags.
    def self.render(marked)
      ERB::Util.html_escape(marked.to_s).gsub(START, '<mark>').gsub(STOP, '</mark>').html_safe
    end

    # The line of a ts_headline fragment with the most phrase hits (then the
    # most ts_headline marks, then the first), as plain one-line text with
    # the phrase hits marked; nil when PG marked nothing (title-only hit).
    def self.line(headline, phrase)
      lines = headline.to_s.each_line.to_a
      return unless lines.any? { |candidate| candidate.include?(START) }

      line = lines.each_with_index.max_by do |candidate, index|
        [ phrase.count(candidate.delete(START + STOP)), candidate.count(START), -index ]
      end.first
      phrase.mark(plain(line.delete(START + STOP)))
    end

    # Words of the texts, for building a Phrase over them.
    def self.words(*texts)
      texts.flat_map { |text| text.to_s.delete(START + STOP).scan(WORD) }
    end

    # Substring queries: the first body line containing the text, clipped
    # around the first occurrence, every occurrence marked; nil when absent.
    def self.substring_line(body, text)
      needle = literal(text)
      line = body.to_s.delete(START + STOP).each_line.find { |candidate| candidate.match?(needle) }
      return unless line

      line = plain(line)
      from = [ (line =~ needle).to_i - 40, 0 ].max
      clip = line[from, SNIPPET_CHARS]
      clip = "… #{clip}" if from.positive?
      clip = "#{clip} …" if from + SNIPPET_CHARS < line.length
      mark_literal(clip, text)
    end

    # Every case-insensitive occurrence of the literal text marked.
    def self.mark_literal(value, text)
      render(value.to_s.delete(START + STOP).gsub(literal(text)) { "#{START}#{Regexp.last_match(0)}#{STOP}" })
    end

    # Markdown block markers and emphasis stripped, whitespace collapsed:
    # snippets are a single line of text, not rendered Markdown.
    def self.plain(line)
      line.to_s
        .sub(/\A\s*(?:[#>]+|[-*+]|\d+[.)])\s+/, '')
        .gsub(/\*+|__|`/, '')
        .gsub(/\s*\|\s*/, ' · ')
        .squish
        .delete_prefix('· ').delete_suffix(' ·')
    end

    def self.literal(text)
      Regexp.new(Regexp.escape(text.to_s), Regexp::IGNORECASE)
    end
    private_class_method :plain, :literal
  end
end
