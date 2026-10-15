# frozen_string_literal: true

module Markdown
  # Text-node helpers for steps that turn parts of the prose into links
  module TextNodes
    extend self

    # Text inside these is never rewritten
    SKIP = %w[a pre code].freeze

    # traverse, not xpath: a fragment's own top-level text nodes are skipped by ".//text()"
    def each(doc, &)
      nodes = []
      doc.traverse { |node| nodes << node if node.text? && node.ancestors.none? { |a| SKIP.include?(a.name) } }
      nodes.each(&)
    end

    # Replaces every match of pattern in node with the block's node; a nil
    # result leaves that match as text. The block gets the MatchData.
    def replace(node, pattern)
      text = node.text
      return unless pattern.match?(text)

      pieces = []
      last = 0
      text.to_enum(:scan, pattern).each do
        match = Regexp.last_match
        replacement = yield(match)
        next unless replacement

        pieces << text[last...match.begin(0)] << replacement
        last = match.end(0)
      end
      return if pieces.empty?

      pieces << text[last..]
      pieces.each do |piece|
        piece = Nokogiri::XML::Text.new(piece, node.document) if piece.is_a?(String)
        node.add_previous_sibling(piece) unless piece.text? && piece.content.empty?
      end
      node.remove
    end
  end
end
