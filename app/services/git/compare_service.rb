# frozen_string_literal: true

module Git
  # Compares two refs of one repository (base...head) and returns a
  # GitObject::Compare object that exposes commits and diffs.
  #
  # Usage:
  #   compare = Git::CompareService.new(repo).call(base_ref, head_ref, straight: false)
  #   compare.commits  # => Array<Commit>
  #   compare.diffs    # => GitObject::DiffCollection
  class CompareService
    def initialize(repo)
      @repo = repo
    end

    def call(base_ref, head_ref, base_sha: nil, straight: false)
      raw = @repo.repository.compare_refs(base_ref, head_ref, straight:)
      Compare.new(raw, @repo, base_sha:, straight:)
    end
  end
end
