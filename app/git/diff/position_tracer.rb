# frozen_string_literal: true

# Finds the diff position in the new diff that corresponds to the same location
# specified by the provided position in the old diff.
module Diff
  class PositionTracer
    attr_accessor :repo
    attr_accessor :old_diff_refs
    attr_accessor :new_diff_refs
    attr_accessor :paths

    def initialize(repo:, old_diff_refs:, new_diff_refs:, paths: nil)
      @repo = repo
      @old_diff_refs = old_diff_refs
      @new_diff_refs = new_diff_refs
      @paths = paths
    end

    def trace(old_position)
      return unless old_position.complete?
      return unless old_diff_refs&.complete? && new_diff_refs&.complete?
      return unless old_position.diff_refs == old_diff_refs

      if old_position.start_line.complete?
        start_line_hash = _trace(old_position.start_line)
        return if start_line_hash.nil?
      end

      if old_position.end_line.complete?
        end_line_hash = _trace(old_position.end_line)
        return if end_line_hash.nil?
      end

      start_line_hash ||= {}
      end_line_hash ||= {}

      diff_file = end_line_hash[:diff_file].presence || start_line_hash[:diff_file]
      return unless diff_file

      new_position = ::Diff::Position.new(
        repository: repo.repository,
        base_sha: diff_file.diff_refs.base_sha,
        start_sha: diff_file.diff_refs.start_sha,
        head_sha: diff_file.diff_refs.head_sha,
        old_path: diff_file.old_path,
        new_path: diff_file.new_path,
        start_new_line: start_line_hash[:new_line],
        start_old_line: start_line_hash[:old_line],
        new_line: end_line_hash[:new_line],
        old_line: end_line_hash[:old_line]
      )

      new_position if new_position.diff_lines(reload: true).map(&:text) == old_position.diff_lines.map(&:text)
    end

    private def _trace(line)
      if line.added?
        trace_added_line(line)
      elsif line.removed?
        trace_removed_line(line)
      else # unchanged
        trace_unchanged_line(line)
      end
    end

    private def trace_added_line(line)
      b_path = line.new_path
      b_line = line.new_line
      b_mode = line.diff_file&.b_mode

      bd_diff = bd_diffs.diff_file_with_old_path(b_path, b_mode)

      d_path = bd_diff&.new_path || b_path
      d_mode = bd_diff&.b_mode || b_mode
      d_line = LineMapper.new(bd_diff).old_to_new(b_line)

      return unless d_line

      cd_diff = cd_diffs.diff_file_with_new_path(d_path, d_mode)

      # c_path = cd_diff&.old_path || d_path
      # c_mode = cd_diff&.a_mode || d_mode
      c_line = LineMapper.new(cd_diff).new_to_old(d_line)

      return if c_line && !valid_line?(cd_diff, c_line, d_line)

      { diff_file: cd_diff, old_line: c_line, new_line: d_line }
    end

    private def trace_removed_line(line)
      a_path = line.old_path
      a_line = line.old_line
      a_mode = line.diff_file&.a_mode

      ac_diff = ac_diffs.diff_file_with_old_path(a_path, a_mode)

      c_path = ac_diff&.new_path || a_path
      c_mode = ac_diff&.b_mode || a_mode
      c_line = LineMapper.new(ac_diff).old_to_new(a_line)

      return unless c_line

      cd_diff = cd_diffs.diff_file_with_old_path(c_path, c_mode)

      # d_path = cd_diff&.new_path || c_path
      # d_mode = cd_diff&.b_mode || c_mode
      d_line = LineMapper.new(cd_diff).old_to_new(c_line)

      return if d_line

      { diff_file: cd_diff, old_line: c_line, new_line: d_line }
    end

    private def trace_unchanged_line(line)
      a_path = line.old_path
      a_line = line.old_line
      b_path = line.new_path
      b_line = line.new_line
      a_mode = line.diff_file&.a_mode
      b_mode = line.diff_file&.b_mode

      ac_diff = ac_diffs.diff_file_with_old_path(a_path, a_mode)

      c_path = ac_diff&.new_path || a_path
      c_mode = ac_diff&.b_mode || a_mode
      c_line = LineMapper.new(ac_diff).old_to_new(a_line)

      bd_diff = bd_diffs.diff_file_with_old_path(b_path, b_mode)
      d_line = LineMapper.new(bd_diff).old_to_new(b_line)

      cd_diff = cd_diffs.diff_file_with_old_path(c_path, c_mode)

      return if d_line.nil?
      return unless valid_line?(cd_diff, c_line, d_line)

      { diff_file: cd_diff, old_line: c_line, new_line: d_line }
    end

    private def valid_line?(diff_file, old_line, new_line)
      !!diff_file&.line_for_old_and_new(old_line, new_line)
    end

    private def ac_diffs
      @ac_diffs ||= compare(
        old_diff_refs.base_sha || old_diff_refs.start_sha,
        new_diff_refs.base_sha || new_diff_refs.start_sha,
        straight: true
      )
    end

    private def bd_diffs
      @bd_diffs ||= compare(old_diff_refs.head_sha, new_diff_refs.head_sha, straight: true)
    end

    private def cd_diffs
      @cd_diffs ||= compare(new_diff_refs.start_sha, new_diff_refs.head_sha)
    end

    private def compare(start_sha, head_sha, straight: false)
      cache_key = [ self.class.name, repo.id, start_sha, head_sha, straight, paths ]

      Gitskiff::SafeRequestStore[cache_key] ||= begin
        compare = CompareService.new(repo, head_sha).execute(repo, start_sha, straight:)
        compare.diffs(paths:, expanded: true)
      end
    end
  end
end
