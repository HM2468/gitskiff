# frozen_string_literal: true

module GitObject
  class Push
    include Gitskiff::Utils::StrongMemoize

    attr_reader :ref, :oldrev, :newrev

    def initialize(repo, oldrev, newrev, ref)
      @repo = repo
      @oldrev = oldrev.presence || GitObject::BLANK_SHA
      @newrev = newrev.presence || GitObject::BLANK_SHA
      @ref = ref
    end

    def branch_name
      strong_memoize(:branch_name) do
        Gitskiff::Git.branch_name(@ref)
      end
    end

    def branch_added?
      Gitskiff::Git.blank_ref?(@oldrev)
    end

    def branch_removed?
      Gitskiff::Git.blank_ref?(@newrev)
    end

    def branch_updated?
      branch_push? && !branch_added? && !branch_removed?
    end

    def force_push?
      Gitskiff::Checks::ForcePush.force_push?(@repo, @oldrev, @newrev)
    end

    def branch_push?
      strong_memoize(:branch_push) do
        Gitskiff::Git.branch_ref?(@ref)
      end
    end

    def modified_paths
      unless branch_updated?
        raise ArgumentError, 'Unable to calculate modified paths!'
      end

      strong_memoize(:modified_paths) do
        @repo.repository.diff_stats(@oldrev, @newrev).paths
      end
    end
  end
end
