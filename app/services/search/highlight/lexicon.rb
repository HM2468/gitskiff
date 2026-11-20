# frozen_string_literal: true

module Search
  module Highlight
    # Exact word-to-lexeme resolution via PG, for callers that have a
    # database connection (list pages): one batched query lexizes every
    # word ts_headline marked, so phrase-chain validation uses PG's own
    # snowball result. This is exact where word_matches? is only an
    # approximation of the remainder rules — derivations like
    # deployment -> deploy (statement stays whole) follow R1/R2 regions
    # that are not worth reimplementing.
    class Lexicon
      def initialize(words)
        words = words.map { |word| bare(word) }.reject(&:blank?).uniq
        @map = words.empty? ? {} : build_map(words)
      end

      def matches?(word, lexeme)
        (@map[bare(word)] || []).include?(lexeme)
      end

      private

      def bare(word)
        word.to_s.downcase.gsub(/\A[^a-z0-9]+|[^a-z0-9]+\z/, '')
      end

      # Hyphenated compounds lexize to compound + parts
      # ('git-hook' -> git-hook / git / hook), so every lexeme of the
      # vector is kept.
      def build_map(words)
        rows = ActiveRecord::Base.connection.select_rows(
          ActiveRecord::Base.sanitize_sql_array(
            [ "SELECT w, to_tsvector('english', w)::text FROM unnest(ARRAY[#{words.map { |w| ActiveRecord::Base.connection.quote(w) }.join(', ')}]) AS w" ]
          )
        )
        rows.to_h { |word, vector| [ word, vector.scan(/'((?:''|[^'])+)':\d+/).map { |lexeme| lexeme[0].gsub("''", "'") } ] }
      end
    end
  end
end
