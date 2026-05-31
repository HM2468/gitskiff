# frozen_string_literal: true

class Doc::FileJob < ApplicationJob
  queue_as :doc_file
  sidekiq_options retry: 3

  def perform(type, *arg)
    options = arg[0]
    case type
    when 'del'
      del_wiki_space(options['wiki_space_id'])
    when 'truncate'
      truncate_recycle(options['user_id'], options['team_id'], options['params'])
    end
  end

  private

  def del_wiki_space(wiki_space_id)
    wiki_space = WikiSpace.find_by(id: wiki_space_id)
    return unless wiki_space

    wiki_space.wiki_entry&.destroy
    wiki_space.destroy
  end

  def truncate_recycle(user_id, team_id, params)
    truncate_params = params.dup.with_indifferent_access
    operate_user    = User.find_by(id: user_id)
    team            = Team.find_by(id: team_id)
    return if operate_user.blank? || team.blank?

    entry_ids = KnowledgeBases::EntryService.new(team, operate_user, truncate_params)
                  .recycle_list.pluck(:id)
    count = entry_ids.count
    return if count.zero?

    destroy_service = DocNodes::DestroyService.new(operate_user, team, truncate_params)
    Rails.cache.write(destroy_service.truncate_redis_key, { status: 300 }, expires_in: 6.hours)

    entry_ids.each_with_index do |entry_id, index|
      entry = WikiEntry.find_by(id: entry_id)
      destroy_service.destroy(entry) if entry.present?
      status = index + 1 == count ? 200 : 300
      Rails.cache.write(destroy_service.truncate_redis_key, { status: })
    end
  end
end
