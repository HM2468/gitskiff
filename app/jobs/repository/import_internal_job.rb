# frozen_string_literal: true

class Repository::ImportInternalJob < ApplicationJob
  include WikiSync
  queue_as :repository_import_internal
  sidekiq_options retry: false

  attr_reader :repo, :source_repo

  def perform(repo_id, source_repo_id, user_id)
    return unless @repo = Repo.find_by(id: repo_id)
    return unless @source_repo = Repo.find_by(id: source_repo_id)
    user = User.find_by(id: user_id)

    import_repository
    import_wiki

    Repos::Branches::SyncService.new(repo, user).call
  rescue => e
    info = {
      repo_id:,
      source_repo_id:,
      error: { name: e.class.name, message: e.message }
    }
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
    repo.after_fetch_failed(e.message, 0)
  end

  private

  def import_repository
    source_repository = source_repo.repository.raw_repository
    repository = repo.repository.raw_repository
    repository.fork_repository(source_repository)
    repo.after_fetch_succeed
  end

  def import_wiki
    return unless source_wiki_info = source_repo.wiki_info

    source_wiki_repository = source_wiki_space.wiki.repository

    wiki_space = WikiSpace.init_for_repo(repo)
    wiki_repository = wiki_space.wiki.repository
    wiki_repository.fork_repository(source_wiki_repository)

    wiki_space.wiki.reload_repository
    sync_wiki_nodes(repo)
  rescue => e
    info = {
      repo: repo.id,
      source_repo: source_repo.id,
      error: { name: e.class.name, message: e.message }
    }
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
  end
end
