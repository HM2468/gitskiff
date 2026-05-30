# frozen_string_literal: true

class Doc::FileJob < ApplicationJob
  queue_as :doc_file
  sidekiq_options retry: 3

  def perform(type, *arg)
    options = arg[0]
    case type
    when 'del'
      del_doc(options['wiki_info_id'])
    when 'truncate'
      truncate_recycle(options['user_id'], options['team_id'], options['params'])
    end
  end

  private

  def del_doc(wiki_info_id)
    return unless wiki_info = WikiInfo.find_by(id: wiki_info_id)

    if repo = wiki_info.repo
      repo.wiki_logs.delete_all
    end
    wiki_info.destroy
  end

  def truncate_recycle(user_id, team_id, params)
    truncate_params = params.dup.with_indifferent_access
    operate_user = User.find_by(id: user_id)
    team = Team.find_by(id: team_id)
    return if operate_user.blank? || team.blank?
    doc_nodes = Wikis::FileService.new(operate_user, team, truncate_params).recycle_list.pluck(:id)
    count = doc_nodes.count
    return if count.zero?
    destroy_service = DocNodes::DestroyService.new(operate_user, team, truncate_params)

    redis_value = { status: 300 }
    Rails.cache.write(destroy_service.truncate_redis_key, redis_value, expires_in: 6.hours)
    doc_nodes.each_with_index do |doc_id, index|
      doc = DocNode.find_by(id: doc_id)
      destroy_service.destroy(doc) if doc.present?
      status = index + 1 == count ? 200 : 300
      Rails.cache.write(destroy_service.truncate_redis_key, { status: })
    end
  end
end
