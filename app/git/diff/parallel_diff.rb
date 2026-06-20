# frozen_string_literal: true

module Diff
  class ParallelDiff
    attr_accessor :diff_file

    def initialize(diff_file)
      @diff_file = diff_file
    end

    def parallelize
      i = 0
      free_right_index = nil

      lines = []
      highlighted_diff_lines = diff_file.highlighted_diff_lines

      highlighted_diff_lines.each do |line|
        if line.removed?
          lines << {
            left: line,
            right: nil
          }
          free_right_index ||= i
          i += 1
        elsif line.added?
          if free_right_index
            lines[free_right_index][:right] = line

            next_free_right_index = free_right_index + 1
            free_right_index = next_free_right_index < i ? next_free_right_index : nil
          else
            lines << {
              left: nil,
              right: line
            }
            free_right_index = nil
            i += 1
          end
        elsif line.meta? || line.unchanged?
          lines << {
            left: line,
            right: line
          }
          free_right_index = nil
          i += 1
        end
      end

      lines
    end
  end
end
