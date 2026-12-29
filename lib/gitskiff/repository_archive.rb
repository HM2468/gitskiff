# frozen_string_literal: true

module Gitskiff
  class RepositoryArchive
    attr_reader :repo, :commit_id, :format, :expected_path

    def initialize(repo, commit_id, format, expected_path = nil)
      @repo = repo
      @commit_id = commit_id
      @format = format
      @expected_path = expected_path
    end

    def archive
      return unless unarchived?

      @repo.repository.raw_repository.archive(commit_id, prefix, format, expected_path)
    end

    def archive_path
      @archive_path ||= repo.repository.raw_repository.archive_path(commit_id, format, expected_path)
    end

    def unarchived?
      !archived? && !archiving?
    end

    def archiving?
      File.exist?(archiving_path)
    end

    def archived?
      File.exist?(archive_path)
    end

    private

    def prefix
      repo.path
    end

    def archiving_path
      archive_path + '.archiving'
    end
  end
end
