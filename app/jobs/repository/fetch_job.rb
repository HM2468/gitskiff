# frozen_string_literal: true

class Repository::FetchJob < ApplicationJob
  include WikiSync
  queue_as :repository_fetch
  sidekiq_options retry: 0

  attr_reader :repo, :authenticated_url

  LFS_ACTION_UPLOAD = 'upload'

  def perform(repo_id, authenticated_url, with_wiki, user_id, need_notify = true, prune = false)
    begin
      @repo = Repo.find(repo_id)
      @authenticated_url = authenticated_url.end_with?('.git') ? authenticated_url : "#{authenticated_url}.git"

      refs_changed = fetch_repo(prune:)
      fetch_wiki if with_wiki

      sync_default_branch if repo.can_sync_default_branch?

      user = User.find_by(id: user_id)
      Events::Factory.sync_repo(repo, user_id) if user.present? && repo.member?(user) && refs_changed
      EventBus::Notification::RepoService.new(action: :syn_fork, actor: user, repo:, kind: Repo::SYNC_FORK).call if need_notify

      repo.page&.execute_hook(user)
      repo.fetch_lfs(user_id, authenticated_url) if user.present?
      Repos::Branches::SyncService.new(repo, user).call
    rescue => e
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}. (#{repo&.path_with_namespace} fetch #{logger_url})"
      repo.after_fetch_failed(e.message, 0)
    end
  end

  private

  def event_name
    :fetch_repository
  end

  def logger_url
    uri = Addressable::URI.parse(authenticated_url)
    uri.userinfo = nil
    uri.to_s
  end

  def wiki_url
    @wiki_url ||= if authenticated_url.end_with?('.git')
      authenticated_url.gsub(/\.git$/, '.wiki.git')
                  else
      authenticated_url + '.wiki.git'
                  end
  end

  def fetch_repo(set_config = {}, prune: false)
    unless repo.repository.exists?
      repo.repository.create_repository
    end
    repo.repository.set_config(set_config) if set_config.present?
    refs_changed = repo.repository.raw_repository.fetch_remote(authenticated_url, prune:, check_refs_changed: true).refs_changed
    repo.after_fetch_succeed(refs_changed:)
    refs_changed
  end

  def fetch_wiki
    wiki_space = WikiSpace.init_for_repo(repo)
    wiki_repository = wiki_space.wiki.repository
    unless wiki_repository.exists?
      wiki_repository.create_repository
    end
    wiki_repository.fetch_remote(wiki_url)

    wiki_space.wiki.reload_repository
    sync_wiki_nodes(repo)
  rescue => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}. (#{repo&.path_with_namespace} fetch wiki #{logger_url})"
  end

  def sync_default_branch
    branch_name = repo.parent.present? ? repo.parent.stored_default_branch : nil
    repo.update_default_branch(branch_name) if branch_name && repo.stored_default_branch != branch_name
  end
end
