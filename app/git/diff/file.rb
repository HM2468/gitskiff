# frozen_string_literal: true

module Diff
  class File
    include Gitskiff::Utils::StrongMemoize

    attr_reader :diff, :repository, :diff_refs

    delegate :new_file?, :deleted_file?, :renamed_file?,
      :old_path, :new_path, :a_mode, :b_mode, :mode_changed?,
      :submodule?, :expanded?, :too_large?, :collapsed?, :line_count, :has_binary_notice?, to: :diff, prefix: false

    def initialize(diff, repository:, diff_refs: nil, stats: nil)
      @diff = diff
      @stats = stats
      @repository = repository
      @diff_refs = diff_refs

      # Ensure items are collected in the the batch
      new_blob_lazy
      old_blob_lazy
    end

    def line_code(line)
      return if line.meta?
      Gitskiff::Git.diff_line_code(file_path, line.new_pos, line.old_pos)
    end

    def line_for_line_code(code)
      diff_lines.find { |line| line_code(line) == code }
    end

    def line_code_for_old_and_new(old_line, new_line)
      line = line_for_old_and_new(old_line, new_line)
      line_code(line) if line
    end

    def line_for_old_and_new(old_line, new_line)
      # This method is normally used to find which line the diff was
      # commented on, and in this context, it's normally the raw diff persisted
      # at "note_diff_files", which is a fraction of the entire diff
      # (it goes from the first line, to the commented line, or
      # one line below). Therefore it's more performant to fetch
      # from bottom to top instead of the other way around.
      diff_lines
        .reverse_each
        .find { |line| line.old_line == old_line && line.new_line == new_line }
    end

    def new_content_sha
      return if deleted_file?
      return @new_content_sha if defined?(@new_content_sha)

      @new_content_sha = diff_refs.try(:head_sha)
    end

    def old_content_sha
      return if new_file?
      return @old_content_sha if defined?(@old_content_sha)

      @old_content_sha = diff_refs.try(:base_sha)
    end

    def new_blob
      strong_memoize(:new_blob) do
        new_blob_lazy&.itself
      end
    end

    def old_blob
      strong_memoize(:old_blob) do
        old_blob_lazy&.itself
      end
    end

    def content_sha
      new_content_sha || old_content_sha
    end

    def blob
      new_blob || old_blob
    end

    def loc
      [ new_blob&.loc.to_i, old_blob&.loc.to_i ].max
    end

    def is_tail?
      return true if diff_lines.to_a.empty?
      last_line = diff_lines.to_a.last
      new_blob&.loc.to_i <= last_line.new_pos && old_blob&.loc.to_i <= last_line.old_pos
    end

    # Array of Gitskiff::DIff::Line objects
    def diff_lines
      @diff_lines ||= Diff::Parser.new.parse(raw_diff.lines, diff_file: self).to_a
    end

    def highlighted_diff_lines
      @highlighted_diff_lines ||=
        Diff::Highlight.new(self, repository: self.repository).highlight
    end

    def parallel_diff_lines
      @parallel_diff_lines ||= Diff::ParallelDiff.new(self).parallelize
    end

    def mode_changed?
      !!(diff.a_mode && diff.b_mode && diff.a_mode != diff.b_mode)
    end

    def raw_diff
      diff.diff.to_s
    end

    def file_path
      new_path.presence || old_path
    end

    def added_lines
      @stats&.additions || diff_lines.count(&:added_without_nonewline?)
    end

    def removed_lines
      @stats&.deletions || diff_lines.count(&:removed_without_nonewline?)
    end

    def file_identifier
      "#{file_path}-#{new_file?}-#{deleted_file?}-#{renamed_file?}"
    end

    def file_identifier_hash
      @file_identifier_hash ||= Digest::SHA1.hexdigest(file_identifier)
    end

    def binary?
      has_binary_notice? || old_blob.try(:binary?) || new_blob.try(:binary?)
    end

    private

    def fetch_blob(sha, path)
      return unless sha

      Blob.lazy(repository, sha, path)
    end

    def new_blob_lazy
      fetch_blob(new_content_sha, file_path)
    end

    def old_blob_lazy
      fetch_blob(old_content_sha, old_path)
    end
  end
end
