# frozen_string_literal: true

module Diff
  module FileCollection
    class Base
      include Gitskiff::Utils::StrongMemoize

      attr_reader :repo, :diff_options, :diff_refs

      delegate :count, :size, :real_size, :empty?, :overflow?, to: :diff_files

      def self.default_options
        ::Commit.max_diff_options.merge(ignore_whitespace_change: false, expanded: false, include_stats: true)
      end

      def initialize(diffable, repo:, diff_options: nil, diff_refs: nil)
        diff_options = self.class.default_options.merge(diff_options || {})

        @diffable = diffable
        @include_stats = diff_options.delete(:include_stats)
        @diffs = diffable.raw_diffs(diff_options)
        @repo = repo
        @diff_options = diff_options
        @diff_refs = diff_refs
        @repository = repo.repository
      end

      def changed_file_count
        diff_stats_collection&.count
      end

      def diff_files
        @diff_files ||= @diffs.decorate! { |diff| decorate_diff!(diff) }
      end

      def diff_file_with_old_path(old_path, a_mode = nil)
        return diff_files.find { |diff_file| diff_file.old_path == old_path } if a_mode.blank?

        diff_files.find { |diff_file| diff_file.old_path == old_path && diff_file.a_mode == a_mode }
      end

      def diff_file_with_new_path(new_path, b_mode = nil)
        return diff_files.find { |diff_file| diff_file.new_path == new_path } if b_mode.blank?

        diff_files.find { |diff_file| diff_file.new_path == new_path && diff_file.b_mode == b_mode }
      end

      private

      def diff_stats_collection
        strong_memoize(:diff_stats) do
          next unless fetch_diff_stats?

          @repository.diff_stats(diff_refs.base_sha, diff_refs.head_sha)
        end
      end

      def fetch_diff_stats?
        # There are scenarios where we don't need to request Diff Stats,
        # when caching for instance.
        @include_stats && diff_refs
      end

      def decorate_diff!(diff)
        stats = diff_stats_collection&.find_by_path(diff.new_path)
        Diff::File.new(diff, repository: @repository, diff_refs:, stats:)
      end
    end
  end
end
