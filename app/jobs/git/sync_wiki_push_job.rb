# frozen_string_literal: true

class Git::SyncWikiPushJob < ApplicationJob
  queue_as :post_receive

  def perform(wiki_id)
    wiki = WikiSpace.find(wiki_id)
    raise IOError, 'Wiki repository unavailable' unless wiki.wiki&.exists?
    service = Repos::Wikis::ListService.new(nil, nil, wiki, {})
    service.invalidate_wiki_list_cache
    service.wikis(false, authorized_sync: true)
  end
end
