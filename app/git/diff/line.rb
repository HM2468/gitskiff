# frozen_string_literal: true

module Diff
  class Line
    attr_reader :line_code, :type, :index, :old_pos, :new_pos
    attr_writer :rich_text
    attr_accessor :text

    def initialize(text, type, index, old_pos, new_pos, parent_file: nil, rich_text: nil)
      @text, @type, @index = text, type, index
      @old_pos, @new_pos = old_pos, new_pos
      @parent_file = parent_file
      @rich_text = rich_text
      @line_code = calculate_line_code
    end

    def old_line
      old_pos unless added? || meta?
    end

    def new_line
      new_pos unless removed? || meta?
    end

    def line
      new_line || old_line
    end

    def unchanged?
      type.nil?
    end

    def added_without_nonewline?
      type == 'new'
    end

    def removed_without_nonewline?
      type == 'old'
    end

    def added?
      %w[new new-nonewline].include?(type)
    end

    def removed?
      %w[old old-nonewline].include?(type)
    end

    def meta?
      %w[match new-nonewline old-nonewline].include?(type)
    end

    def meta_positions
      return unless meta?

      { old_pos:, new_pos: }
    end

    def discussable?
      !meta?
    end

    def rich_text
      @rich_text ||= ERB::Util.html_escape(text)
    end

    def is_first?
      new_pos <= 1 && old_pos <= 1
    end

    def as_json(options = nil)
      {
        line_code:,
        type:,
        old_line:,
        new_line:,
        text:,
        rich_text: diff_line_content,
        meta_positions:
      }
    end

    def diff_line_content
      if rich_text.blank?
        '&nbsp;'.html_safe
      else
        # We can't use `sub` because the HTML-safeness of `line` will not survive.
        rich_text[0] = '' if rich_text.start_with?('+', '-', ' ')
        rich_text
      end
    end

  private

    def calculate_line_code
      @parent_file&.line_code(self)
    end
  end
end
