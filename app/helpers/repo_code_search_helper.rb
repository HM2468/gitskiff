# frozen_string_literal: true

module RepoCodeSearchHelper
  # One hunk of a result, drawn like the code view (repos/blobs/show): the same
  # highlighter and rows, numbered as in the file, the matched lines selected.
  # line_url (number => href) is nil when the file cannot be opened.
  def code_search_hunk(path, hunk, line_url:)
    code = hunk.map { |line| line[:content] }.join("\n")
    Gitskiff::Highlight.new(path, code, first_line: hunk.first[:number], line_url:,
                                        selected_lines: hunk.filter_map { |line| line[:number] if line[:match] })
                       .highlight(code, continue: false)
  end
end
