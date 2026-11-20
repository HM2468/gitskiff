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
