# frozen_string_literal: true

module Search
  # Search-hit marking. PG decides what matches: list snippets and titles
  # come from ts_headline, and the words marked inside an opened document
  # are the document's own words PG stems to a query lexeme. Everything
  # here only escapes, trims and turns the marker characters into <mark>.
  module Highlight
    START = "\u0001"
    STOP = "\u0002"
    # One short fragment around the first hit; callers keep only its line.
    SNIPPET_OPTIONS = "StartSel=#{START}, StopSel=#{STOP}, MaxFragments=1, MaxWords=20, MinWords=8, " \
                      'ShortWord=0, FragmentDelimiter= … '.freeze
    # The whole text with every hit marked (titles).
    FULL_OPTIONS = "StartSel=#{START}, StopSel=#{STOP}, HighlightAll=true".freeze
    SNIPPET_CHARS = 120
    WORD = /[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/

    # Escapes the text, then turns the markers into <mark> tags.
    def self.render(marked)
      ERB::Util.html_escape(marked.to_s).gsub(START, '<mark>').gsub(STOP, '</mark>').html_safe
    end

    # The line of a ts_headline fragment with the most hits (the first on a
    # tie), as plain one-line text; nil when nothing is marked (the hit is
    # title-only).
    def self.line(headline)
      line = headline.to_s.each_line.max_by.with_index { |candidate, index| [ candidate.count(START), -index ] }
      render(plain(line)) if line&.include?(START)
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

    # The distinct words of the text (lowercased) that PG's english config
    # stems to one of the lexemes, in one query. The opened-document
    # highlighter marks exactly these as whole words.
    def self.matching_words(text, lexemes)
      words = text.to_s.downcase.scan(WORD).uniq
      return [] if words.empty? || lexemes.empty?

      ActiveRecord::Base.connection.select_values(
        ActiveRecord::Base.sanitize_sql_array([
          'SELECT w FROM unnest(ARRAY[?]::text[]) AS w ' \
          "WHERE tsvector_to_array(to_tsvector('english', w)) && ARRAY[?]::text[]",
          words, lexemes
        ])
      )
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
