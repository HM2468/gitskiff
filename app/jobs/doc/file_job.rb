# frozen_string_literal: true

class Doc::FileJob < ApplicationJob
  queue_as :doc_file
  sidekiq_options retry: 3

  def perform(type, *arg)
    options = arg[0]
    case type
    when 'del'
      del_wiki_space(options['wiki_space_id'])
    end
  end

  private

  def del_wiki_space(wiki_space_id)
    wiki_space = WikiSpace.find_by(id: wiki_space_id)
    return unless wiki_space

    wiki_space.wiki_entry&.destroy
    wiki_space.destroy
  end
end
