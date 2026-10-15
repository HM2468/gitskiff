# frozen_string_literal: true

module Markdown
  # Plain-text input (commit messages): http(s) URLs become links
  module Autolink
    extend self

    # Trailing punctuation belongs to the sentence, not the URL
    URL = /https?:\/\/[^\s<>"'`]+(?<![.,;:!?)\]}])/

    def call(doc, _context)
      TextNodes.each(doc) do |node|
        TextNodes.replace(node, URL) { |match| doc.document.create_element('a', match[0], href: match[0]) }
      end
    end
  end
end
