# frozen_string_literal: true

module WikiSync
  extend ActiveSupport::Concern

  private

  def sync_wiki_nodes(repo)
    return unless repo.present?
    wiki_space = repo.wiki_space || WikiSpace.init_for_repo(repo)
    return unless wiki_space
    Repos::Wikis::ListService.new(nil, nil, wiki_space, {}).wikis
  rescue => ex
    Gitskiff::AppLogger.info "WikiSync#sync_wiki_nodes failed for repo #{repo&.id}: #{ex.message}"
  end
end
