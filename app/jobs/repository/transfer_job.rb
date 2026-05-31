# frozen_string_literal: true

class Repository::TransferJob < ApplicationJob
  include WikiSync
  queue_as :repository_transfer
  sidekiq_options retry: 3

  attr_reader :repo, :action, :target_id

  delegate :repository, to: :repo

  def perform(repo_id, args = {})
    args.symbolize_keys!

    @repo = Repo.find(repo_id)

    @action = args[:action]
    @target_id = args[:target_id]

    @info = {
      repo_id:,
      path_with_namespace: repo.path_with_namespace,
      args: args.as_json,
      storage: repo.storages,
      disk_path: repo.disk_path
    }
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{@info.to_json}"

    transfer_repository
    transfer_wiki

    user = notification
    repo.page.try(:execute_hook, user)
  ensure
    Namespace.find_by(id: args[:namespace_id])&.decr_transfer_count
  end

  private

  def transfer_repository
    result = Storages::MigrateRepoService.new(repo).call
    if result[:status] != :success
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{result}"
    elsif repo.team_id == Team::OPENHARMONY_ID
      update_storage(repo, repo.repository.raw_repository)
    end

    repo.expire_repo_cache
  rescue Exception => e
    info = @info.merge(error: e.message)
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
    raise e
  end

  def transfer_wiki
    return unless wiki_info = repo.wiki_info

    result = Storages::MigrateWikiInfoService.new(wiki_info).call
    if result[:status] != :success
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{result}"
    elsif repo.team_id == Team::OPENHARMONY_ID
      update_storage(wiki_info, wiki_info.wiki.repository)
    end

    wiki_info.wiki.reload_repository
    sync_wiki_nodes(repo)
  rescue Exception => e
    info = @info.merge(error: e.message)
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
    raise e
  end

  def update_storage(wiki_info_or_repo, source_repository)
    storage = repo.team.address
    return if storage == source_repository.storage

    repo.repo_fetch_key_cache(source_repository.gl_repository)

    target_repository = Gitskiff::Git::Repository.new(
      storage,
      source_repository.relative_path,
      source_repository.gl_repository,
      source_repository.gl_repo_path)
    target_repository.replicate(source_repository)

    wiki_info_or_repo.update_column(:storages, storage)
    source_repository.remove_by_trans

    repo.del_fetch
  end

  def notification
    case action
    when Repo::REPO_TO['PERSON']
      return unless transfer = TransferConfirm.find_by(id: target_id)
      Notification::RepoService.new(action: :transfer, actor: transfer.author, target: transfer, repo:, kind: action).call
      transfer.author
    when Repo::REPO_TO['MEMBER'], Repo::REPO_TO['GROUP'], Repo::REPO_TO['TEAM']
      user = User.find_by(id: target_id)
      Notification::RepoService.new(action: :transfer, actor: user, repo:, kind: action).call
      user
    end
  end
end
