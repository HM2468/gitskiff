# frozen_string_literal: true

module Git
  # Expands a diff file to show every line with syntax highlighting.
  # Produces three HTML fragment strings for unified and split-diff views.
  #
  # Usage:
  #   result = Git::DiffExpansionService.new(diff_file, blob).call
  #   result[:unified_html]  # => String (HTML table rows)
  #   result[:split_html_l]  # => String
  #   result[:split_html_r]  # => String
  class DiffExpansionService
    def initialize(diff_file, blob)
      @diff_file = diff_file
      @blob      = blob
    end

    def call
      file_lines   = @blob.data.to_s.lines
      hl_lines     = highlighted_lines(file_lines)
      dl_index     = index_diff_lines

      build_rows(file_lines, hl_lines, dl_index)
    end

    private

    def highlighted_lines(file_lines)
      Gitskiff::Highlight.new(::File.basename(@diff_file.file_path), @blob.data, line_numbers: false)
                         .highlight(@blob.data, continue: false, plain: false)
                         .lines.map { |l| l.chomp.html_safe }
    rescue StandardError
      file_lines.map { |l| ERB::Util.html_escape(l.chomp) }
    end

    # Build lookup structures from the diff's highlighted lines.
    # Returns { by_new_line:, del_before: , trailing_del: }
    def index_diff_lines
      by_new    = {}
      del_before = Hash.new { |h, k| h[k] = [] }
      pending   = []

      @diff_file.highlighted_diff_lines.each do |dl|
        next if dl.meta?
        rich = dl.diff_line_content

        if dl.removed?
          pending << rich
        elsif dl.added?
          del_before[dl.new_line].concat(pending); pending = []
          by_new[dl.new_line] = { type: :add, rich: }
        else
          del_before[dl.new_line].concat(pending); pending = []
          by_new[dl.new_line] = { type: :ctx, rich: }
        end
      end

      { by_new_line: by_new, del_before:, trailing_del: pending }
    end

    def build_rows(file_lines, hl_lines, idx)
      unified = []
      left    = []
      right   = []

      file_lines.each_with_index do |_raw, i|
        n = i + 1

        (idx[:del_before][n] || []).each do |rich|
          unified << del_row(rich)
          left    << del_split_row(rich)
          right   << blank_split_row
        end

        entry = idx[:by_new_line][n]
        if entry&.dig(:type) == :add
          rich = entry[:rich]
          unified << add_row(n, rich)
          left    << blank_split_row
          right   << add_split_row(n, rich)
        else
          ctx_rich = hl_lines[i] || ERB::Util.html_escape(file_lines[i]&.chomp.to_s)
          unified << ctx_row(n, ctx_rich)
          left    << ctx_split_row_l(n, ctx_rich)
          right   << ctx_split_row_r(n, ctx_rich)
        end
      end

      idx[:trailing_del].each do |rich|
        unified << del_row(rich)
        left    << del_split_row(rich)
        right   << blank_split_row
      end

      { unified_html: unified.join, split_html_l: left.join, split_html_r: right.join }
    end

    def del_row(rich)
      "<tr class=\"diff-row-del\"><td class=\"diff-ln\"></td><td class=\"diff-ln\"></td><td class=\"diff-code\"><span class=\"diff-marker\">-</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def add_row(n, rich)
      "<tr class=\"diff-row-add\"><td class=\"diff-ln\"></td><td class=\"diff-ln\">#{n}</td><td class=\"diff-code\"><span class=\"diff-marker\">+</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def ctx_row(n, rich)
      "<tr class=\"diff-row-ctx\"><td class=\"diff-ln\">#{n}</td><td class=\"diff-ln\">#{n}</td><td class=\"diff-code\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def del_split_row(rich)
      "<tr class=\"diff-split-del\"><td class=\"diff-split-ln diff-split-ln-l\"></td><td class=\"diff-split-code diff-split-code-l\"><span class=\"diff-marker\">-</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def add_split_row(n, rich)
      "<tr class=\"diff-split-add\"><td class=\"diff-split-ln diff-split-ln-r\">#{n}</td><td class=\"diff-split-code diff-split-code-r\"><span class=\"diff-marker\">+</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def ctx_split_row_l(n, rich)
      "<tr class=\"diff-split-ctx\"><td class=\"diff-split-ln diff-split-ln-l\">#{n}</td><td class=\"diff-split-code diff-split-code-l\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def ctx_split_row_r(n, rich)
      "<tr class=\"diff-split-ctx\"><td class=\"diff-split-ln diff-split-ln-r\">#{n}</td><td class=\"diff-split-code diff-split-code-r\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
    end

    def blank_split_row
      '<tr><td class="diff-split-ln" style="background:#fafafa;border-right-color:#d0d7de"></td><td class="diff-split-code" style="background:#fafafa"><span class="diff-marker"> </span><span class="diff-code-inner"> </span></td></tr>'
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
DiffFileExpansionService = Git::DiffExpansionService
