# frozen_string_literal: true

module Mentions
  # Usernames @mentioned in a comment body, as notification identities.
  #
  #   Mentions::Parser.usernames("Hi @Alice and `@bob`") # => ["alice"]
  #
  # Reads the prose the way Markdown::References links it: the parsed comment,
  # its text nodes outside links and code, matched with the same pattern. Quoted
  # text is skipped too, so quoting someone does not notify the people they
  # mentioned. Only valid usernames count (lowercased, first occurrence order);
  # display names and team remarks never do.
  module Parser
    extend self

    # A comment notifies at most this many users
    MAX_USERNAMES = 20

    SKIP = (Markdown::TextNodes::SKIP + %w[blockquote]).freeze

    def usernames(body)
      return [] if body.blank?

      names = []
      Markdown::Renderer.note_fragment(body).traverse do |node|
        next unless node.text? && node.ancestors.none? { |a| SKIP.include?(a.name) }

        node.text.scan(Markdown::References::PATTERN) { names << Regexp.last_match[:user] }
      end
      names.compact
           .select { |name| name.match?(Gitskiff::PathRegex.username_regex) }
           .map(&:downcase)
           .uniq
           .first(MAX_USERNAMES)
    end
  end
end
