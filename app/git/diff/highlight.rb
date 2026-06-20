# frozen_string_literal: true

module Diff
  class Highlight
    include Gitskiff::Utils::StrongMemoize

    attr_reader :diff_lines, :raw_lines, :repository, :old_path, :new_path

    def initialize(diff_lines, repository: nil, old_path: nil, new_path: nil)
      @repository = repository

      if diff_lines.is_a?(Diff::File)
        diff_file = diff_lines
        @diff_lines = diff_file.diff_lines
        @old_path = diff_file.old_path || diff_file.new_path
        @new_path = diff_file.new_path || diff_file.old_path
      else
        @diff_lines = diff_lines
      end

      @old_path ||= old_path
      @new_path ||= new_path
      @raw_lines = @diff_lines.map(&:text)
    end

    def highlight
      highlight_new_lines
      highlight_old_lines

      @diff_lines.map.with_index do |diff_line, i|
        # ignore highlighting for "match" lines
        next diff_line if diff_line.meta?

        rich_line = highlight_line(diff_line) || diff_line.rich_text

        if line_inline_diffs = inline_diffs[i]
          begin
            rich_line = InlineDiffMarker.new(diff_line.text, rich_line).mark(line_inline_diffs)
          # This should only happen when the encoding of the diff doesn't
          # match the blob, which is a bug. But we shouldn't fail to render
          # completely in that case, even though we want to report the error.
          rescue RangeError => e
            Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e.message}"
          end
        end

        diff_line.rich_text = rich_line

        diff_line
      end
    end

  private

    def inline_diffs
      @inline_diffs ||= Diff::InlineDiff.for_lines(raw_lines)
    end

    def line_mapper
      @line_mapper ||= {}
    end

    def highlight_line(diff_line)
      type, num = line_mapper[diff_line.index]
      rich_line = type == 'new' ? new_lines[num] : old_lines[num]

      # Only update text if line is found. This will prevent
      # tickets with submodules given the line only exists in diff content.
      if rich_line
        line_prefix = diff_line.text =~ /\A(.)/ ? $1 : ' '
        "#{line_prefix}#{rich_line}".html_safe
      end
    end

    def old_lines
      strong_memoize(:old_lines) do
        num = 0
        old_text = diff_lines.each_with_object(+'') do |diff_line, text|
          next if diff_line.added? || diff_line.meta?
          line_mapper[diff_line.index] = [ 'old', num ]
          num += 1
          text.concat(diff_line.text[1..-1]) # remove '-'/' ' prefix
        end
        highlighted_blob_lines(old_path, old_text)
      end
    end
    alias :highlight_old_lines :old_lines

    def new_lines
      strong_memoize(:new_lines) do
        num = 0
        new_text = diff_lines.each_with_object(+'') do |diff_line, text|
          next if diff_line.removed? || diff_line.meta?
          line_mapper[diff_line.index] = [ 'new', num ]
          num += 1
          text.concat(diff_line.text[1..-1]) # remove '+'/' ' prefix
        end
        highlighted_blob_lines(new_path, new_text)
      end
    end
    alias :highlight_new_lines :new_lines

    def highlighted_blob_lines(path, text)
      Gitskiff::Highlight.highlight(::File.basename(path), text, line_numbers: false).lines
    end
  end
end
