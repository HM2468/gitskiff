# frozen_string_literal: true

module Search
  class Query
    MAX_LENGTH = 200
    CJK = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/

    attr_reader :text, :mode

    def initialize(raw, ticket: false)
      @text = raw.to_s.strip.first(MAX_LENGTH)
      @mode = if text.blank?
        :none
              elsif ticket && text.match?(/\A(?:#\d+|#?[A-Z][A-Z0-9]{5}|[A-Za-z][\w]*-\d+)\z/)
        :ident
              elsif text.match?(CJK)
        :substring
              elsif phrase_terms.empty?
        :substring
              else
        :fulltext
              end
    end

    def pattern
      "%#{ActiveRecord::Base.sanitize_sql_like(text)}%"
    end

    # Phrase lexemes in query order — parallel to phrase_gaps.
    def phrase_lexemes
      phrase_terms.map(&:first)
    end

    # Word gaps between consecutive lexemes (1 = adjacent). ts_headline
    # marks every lexeme occurrence in the chosen fragments regardless of
    # phrase adjacency, so Highlight uses these gaps to keep only the
    # marks that actually form the phrase.
    def phrase_gaps
      phrase_terms.each_cons(2).map { |(_, a), (_, b)| b - a }
    end

    # [leading, trailing] stop-word tokens around the lexeme phrase —
    # 'How MCP works' → [['how'], []]. PG drops them from the tsquery so
    # they never get marked; the highlighter absorbs them back into the
    # matched span when the adjacent document words really are those stop
    # words. Returns [[], []] when the Ruby tokenization does not line up
    # with PG's lexeme positions.
    def phrase_stop_words
      @phrase_stop_words ||= begin
        tokens = text.scan(/[A-Za-z0-9]+(?:['.’-][A-Za-z0-9]+)*/).map(&:downcase)
        last_position = phrase_terms.last[1]
        aligned = tokens.length >= last_position &&
                  phrase_terms.all? { |lexeme, pos| tokens[pos - 1]&.start_with?(lexeme) }
        aligned ? [ tokens[0...phrase_terms.first[1] - 1], tokens[last_position..] ] : [ [], [] ]
      end
    end

    # Stimulus value payload for the client-side highlighter on an opened
    # item (KB document, ticket description): the phrase's lexemes, gaps and
    # absorbed stop words for fulltext queries, the literal text for
    # substring queries. nil when the query cannot mark anything (none and
    # ident modes).
    def mark_values
      return unless %i[fulltext substring].include?(mode)

      if mode == :fulltext
        leading, trailing = phrase_stop_words
        { lexemes: phrase_lexemes, gaps: phrase_gaps, stops: [ leading, trailing ] }
      else
        { text: }
      end
    end

    # Exact-phrase tsquery SQL built from PG's own analysis of the text.
    # The lexemes must appear in the query's order with the same word gaps
    # — stop words are skipped but their positions are counted — so
    # "How MCP works" matches the same wording, never the same words
    # scattered anywhere in a document. A single word is a plain lexeme
    # match. The lexemes come from to_tsvector (already lowercased and
    # stemmed) and connection.quote escapes the literal, so the result is
    # safe to interpolate into match / rank / headline expressions.
    def tsquery_sql
      inner = phrase_terms.first[0]
      phrase_terms.each_cons(2) do |(_, prev_pos), (lexeme, pos)|
        inner += (pos - prev_pos == 1 ? ' <-> ' : " <#{pos - prev_pos}> ") + lexeme
      end
      "#{ActiveRecord::Base.connection.quote(inner)}::tsquery"
    end

    private

    # [lexeme, first position] pairs, in the order the words appear.
    # A repeated word keeps only its first position.
    def phrase_terms
      @phrase_terms ||= begin
        vector = ActiveRecord::Base.connection.select_value(
          ActiveRecord::Base.sanitize_sql_array([ "SELECT to_tsvector('english', ?)::text", text ])
        ).to_s
        vector.scan(/'((?:''|[^'])+)':(\d+)/)
              .map { |lexeme, pos| [ lexeme.gsub("''", "'"), pos.to_i ] }
              .uniq { |lexeme, _| lexeme }
              .sort_by { |_, pos| pos }
      end
    end
  end
end
