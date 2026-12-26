# frozen_string_literal: true

module RepoCodeSearchHelper
  # A result line, escaped, with every occurrence of the query marked. A long
  # line is cut to the part around its first occurrence.
  def code_search_line(content, query)
    pattern = Regexp.new(Regexp.escape(query.strip), Regexp::IGNORECASE)
    if content.length > 300
      start = [ (content =~ pattern).to_i - 100, 0 ].max
      content = "#{'…' if start.positive?}#{content[start, 300]}…"
    end

    parts = content.split(Regexp.new("(#{pattern.source})", Regexp::IGNORECASE), -1)
    safe_join(parts.each_with_index.map { |part, i| i.odd? ? tag.mark(part, class: 'bg-amber-200 text-gray-900') : part })
  end
end
