# frozen_string_literal: true

module Search
  module Highlight
    # The query phrase as one whole-word pattern, used to mark hits in
    # snippets, titles (server) and opened documents (client, via
    # #client_values). Each query word becomes the set of candidate words
    # PG stems to the same lexeme (one to_tsvector query over the query
    # words and the candidates); stop words, which PG drops, match their
    # literal form. Consecutive query words keep the query's joiner: a
    # hyphen ('git-hook') must be a hyphen, a space matches any run of
    # spaces or punctuation. So 'git-hook' marks 'git-hook' and 'git-hooks'
    # as one span, never a lone 'git' or 'hook'.
    class Phrase
      attr_reader :terms, :joiners

      # +tokens+ are the query words, +joiners+ the separator kind before
      # each word after the first (:hyphen / :space), +words+ the candidate
      # words found in the text to mark.
      def initialize(tokens, joiners, words)
        tokens = tokens.map(&:downcase)
        words = words.map(&:downcase).uniq
        lexemes = lexemes_of(tokens | words)
        @joiners = joiners
        @terms = tokens.map do |token|
          own = lexemes.fetch(token, [])
          own.empty? ? [ token ] : words.select { |word| lexemes.fetch(word, []).intersect?(own) }
        end
      end

      def empty?
        terms.empty? || terms.any?(&:empty?)
      end

      def regexp
        return if empty?

        body = terms.each_with_index.map do |alternatives, index|
          term = "(?:#{alternatives.sort_by { |word| -word.length }.map { |word| Regexp.escape(word) }.join('|')})"
          index.zero? ? term : "#{joiners[index - 1] == :hyphen ? '-' : '[^\p{L}\p{N}]+'}#{term}"
        end.join
        Regexp.new("(?<![\\p{L}\\p{N}])#{body}(?![\\p{L}\\p{N}])", Regexp::IGNORECASE)
      end

      # Number of phrase hits in the text.
      def count(text)
        pattern = regexp
        pattern ? text.to_s.scan(pattern).size : 0
      end

      # The text escaped, with every phrase hit wrapped in <mark>.
      def mark(text)
        pattern = regexp
        text = text.to_s.delete(START + STOP)
        Highlight.render(pattern ? text.gsub(pattern) { "#{START}#{Regexp.last_match(0)}#{STOP}" } : text)
      end

      # Stimulus values for the search_highlight controller, which builds
      # the same pattern in JS.
      def client_values
        { terms:, joiners: joiners.map(&:to_s) } unless empty?
      end

      private

      def lexemes_of(words)
        return {} if words.empty?

        ActiveRecord::Base.connection.select_rows(
          ActiveRecord::Base.sanitize_sql_array([
            "SELECT w, array_to_string(tsvector_to_array(to_tsvector('english', w)), ' ') " \
            'FROM unnest(ARRAY[?]::text[]) AS w', words
          ])
        ).to_h { |word, vector| [ word, vector.to_s.split ] }
      end
    end
  end
end
