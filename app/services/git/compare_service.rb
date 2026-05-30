# frozen_string_literal: true

module Git
  # Compares two refs — optionally across different repositories — and
  # returns a Gitskiff::Git::Compare object that exposes commits and diffs.
  #
  # Usage:
  #   compare = Git::CompareService.new(source_repo, source_ref).call(
  #     target_repo, target_ref, straight: false
  #   )
  #   compare.commits  # => Array<Commit>
  #   compare.diffs    # => Gitskiff::Git::DiffCollection
  class CompareService
    def initialize(source_repo, source_ref)
      @source_repo = source_repo
      @source_ref  = source_ref
    end

    def call(target_repo, target_ref, base_sha: nil, straight: false)
      raw = target_repo.repository.compare_source_branch(
        target_ref,
        @source_repo.repository,
        @source_ref,
        straight:
      )
      Compare.new(raw, target_repo, base_sha:, straight:)
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
CompareService = Git::CompareService
