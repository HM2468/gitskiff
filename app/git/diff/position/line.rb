# frozen_string_literal: true

module Diff
  class Position
    class Line
      include Gitskiff::Utils::StrongMemoize

      attr_reader :position
      attr_reader :old_line
      attr_reader :new_line

      delegate :base_sha, :start_sha, :head_sha, :file_identifier_hash, :old_path, :new_path, :diff_file,
               to: :position, allow_nil: true
      delegate :text, to: :diff_line, allow_nil: true

      def initialize(position, old_line, new_line, line_code = nil)
        @position = position
        @old_line = old_line
        @new_line = new_line
        @line_code = line_code
      end

      def line_code
        return @line_code if @line_code.present?

        strong_memoize(:_line_code) do
          diff_file&.line_code_for_old_and_new(old_line, new_line) if complete?
        end
      end

      def diff_line
        strong_memoize(:diff_line) do
          diff_file&.line_for_old_and_new(old_line, new_line) if complete?
        end
      end

      def diff_index
        diff_line&.index
      end

      def complete?
        old_line.present? || new_line.present?
      end

      def type
        return if old_line && new_line
        return 'new' if new_line
        'old'
      end

      def unchanged?
        type.nil?
      end

      def added?
        type == 'new'
      end

      def removed?
        type == 'old'
      end

      def ==(other)
        other.is_a?(self.class) &&
        self.new_line == other.new_line &&
        self.old_line == other.old_line &&
        self.line_code == other.line_code
      end
    end
  end
end
