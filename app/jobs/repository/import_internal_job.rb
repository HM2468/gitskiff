# frozen_string_literal: true

class Repository::ImportInternalJob < ApplicationJob
  queue_as :repository_import_internal
  sidekiq_options retry: false

  attr_reader :repo, :source_repo

  def perform(repo_id, source_repo_id, user_id)
    return unless @repo = Repo.find_by(id: repo_id)
    return unless @source_repo = Repo.find_by(id: source_repo_id)
    repo.import_started!
    user = User.find_by(id: user_id)

    import_repository

    Repos::Branches::SyncService.new(repo, user).call
  rescue => e
    info = {
      repo_id:,
      source_repo_id:,
      error: { name: e.class.name, message: e.message }
    }
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
    repo.after_fetch_failed(e.message)
  end

  private

  def import_repository
    source_repository = source_repo.repository.raw_repository
    repository = repo.repository.raw_repository
    repository.fork_repository(source_repository)
    repo.after_fetch_succeed
  end
end
