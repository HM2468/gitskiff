# frozen_string_literal: true

module Diff
  class BlobExcerpt
    attr_reader :blob, :start_pos, :limit, :old_start_pos

    def initialize(blob, start_pos:, limit:, old_start_pos:)
      @blob = blob
      blob.define_singleton_method(:large?) { false }
      @start_pos = start_pos
      @limit = limit
      @old_start_pos = old_start_pos
    end

    def highlighted_diff_lines
      diff_lines.map.with_index do |diff_line, index|
        diff_line.rich_text = highlight_line(diff_line, index)
        diff_line
      end
    end

    def parallel_diff_lines
      @parallel_diff_lines ||= highlighted_diff_lines.map do |line|
        { left: line, right: line }
      end
    end

    private

    def highlight_line(diff_line, index)
      return unless diff_line

      rich_line = highlighted_blob_lines[index].try(:html_safe)

      if rich_line
        " #{rich_line}".html_safe
      end
    end

    def lines
      @lines ||= blob.lines[start_pos - 1...start_pos - 1 + limit] || []
    end

    def diff_lines
      lines.each_with_index.map do |line, index|
        Diff::Line.new(line, nil, nil, old_start_pos + index, start_pos + index)
      end
    end

    def highlighted_blob_lines
      @highlighted_blob_lines ||= Gitskiff::Highlight.highlight(blob.name, blob.data, content: lines.join($/), line_numbers: false).lines
    end
  end
end
