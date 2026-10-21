# frozen_string_literal: true

module Diff
  class InlineDiffMarker < Gitskiff::StringRangeMarker
    def initialize(line, rich_line = nil)
      super(line, rich_line || line)
    end

    def mark(line_inline_diffs, mode: nil)
      # text is a slice of the already-escaped rich line; mark the wrapper safe
      # so SafeBuffer#[]= does not escape the span into literal markup
      super(line_inline_diffs) do |text, left:, right:|
        %(<span class="#{html_class_names(left, right, mode)}">#{text}</span>).html_safe
      end
    end

    private

    def html_class_names(left, right, mode)
      class_names = [ 'idiff' ]
      class_names << 'left' if left
      class_names << 'right' if right
      class_names << mode if mode
      class_names.join(' ')
    end
  end
end
