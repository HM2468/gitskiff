# frozen_string_literal: true

module Repos
  module PullRequests
    class DiffPreview
      RESPONSE_BYTES = 2.megabytes

      Entry = Data.define(:file_path, :old_path, :added_lines, :removed_lines, :old_mode, :new_mode) do
        def new_file? = old_mode.zero?
        def deleted_file? = new_mode.zero?
        alias_method :additions, :added_lines
        alias_method :deletions, :removed_lines
      end

      def initialize(repo, base, head)
        @repo = repo
        @base = base
        @head = head
      end

      def entries
        return [] if @base.blank? || @head.blank?

        @entries ||= Rails.cache.fetch(["pr-diff-directory-v1", @repo.id, @base, @head], expires_in: 30.minutes) do
          repository = @repo.repository.raw_repository
          stats = repository.diff_stats(@base, @head)
          repository.diff_deltas(@base, @head).map do |delta|
            path = delta.to_path.presence || delta.from_path
            stat = stats.find_by_path(path)
            Entry.new(path.dup.force_encoding("UTF-8").scrub, delta.from_path.dup.force_encoding("UTF-8").scrub,
                      stat&.additions.to_i, stat&.deletions.to_i, delta.old_mode, delta.new_mode)
          end
        end
      end

      def patches(batch)
        return {} if batch.empty?

        paths = batch.flat_map { |entry| [entry.old_path, entry.file_path] }.reject(&:empty?).uniq
        pathspecs = paths.map { |path| ":(literal)#{path}" }
        refs = Diff::DiffRefs.new(base_sha: @base, start_sha: @base, head_sha: @head)
        by_path = batch.index_by(&:file_path)
        files = {}
        @repo.repository.raw_repository.diff(@base, @head, Commit.max_diff_options.merge(expanded: true), *pathspecs).each do |patch|
          entry = by_path[patch.new_path.presence || patch.old_path]
          next unless entry

          files[entry.file_path] = Diff::File.new(patch, repository: @repo.repository, diff_refs: refs, stats: entry)
        end
        files
      end
    end
  end
end
