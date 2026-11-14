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
  end

  private

  # Disk paths are id-hashed and never change with the namespace, so a
  # transfer needs no storage move — only cache expiry.
  def transfer_repository
    repo.expire_repo_cache
  rescue Exception => e
    info = @info.merge(error: e.message)
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
    raise e
  end

  def transfer_wiki
    return unless wiki_space = repo.wiki_space

    wiki_space.wiki.reload_repository
    sync_wiki_nodes(repo)
  rescue Exception => e
    info = @info.merge(error: e.message)
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"
    raise e
  end
end
