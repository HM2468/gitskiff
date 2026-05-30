# frozen_string_literal: true

class Repository::ImportJob < Repository::FetchJob
  queue_as :repository_import
  sidekiq_options retry: false

  attr_reader :repo, :authenticated_url

  def perform(repo_id, authenticated_url, set_config = {}, user_id)
    @repo = Repo.find(repo_id)
    @authenticated_url = authenticated_url
    user = User.find_by(id: user_id)

    fetch_repo(set_config)
    fetch_wiki

    sync_default_branch if repo.can_sync_default_branch?
    Repos::Branches::SyncService.new(repo, user).call
    repo.fetch_lfs(user_id, authenticated_url) if user.present?
  rescue => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}. (#{repo&.path_with_namespace} import #{logger_url})"
    repo.after_fetch_failed(e.message, 0)
  end
end
