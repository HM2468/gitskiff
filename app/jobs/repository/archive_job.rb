# frozen_string_literal: true

class Repository::ArchiveJob < ApplicationJob
  queue_as :repository_archive
  sidekiq_options retry: 0

  def perform(repo_id, commit_id, prefix, format, expected_path)
    repo = Repo.find(repo_id)
    archive = Gitskiff::RepositoryArchive.new(repo, commit_id, format, expected_path)
    archive.archive
  end
end
