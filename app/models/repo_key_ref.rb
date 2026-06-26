# == Schema Information
#
# Table name: repo_key_refs(Deploy key - repository mappings)
#
#  id            :integer          not null, primary key
#  enabled       :boolean          default(TRUE)
#  created_at    :datetime
#  updated_at    :datetime
#  deploy_key_id :integer          not null
#  repo_id       :integer          not null
#
# Indexes
#
#  index_deploy_key_repo           (repo_id,deploy_key_id)
#  index_deploy_keys_repos_on_key  (deploy_key_id,enabled,repo_id)
#

class RepoKeyRef < ActiveRecord::Base
  belongs_to :repo
  belongs_to :deploy_key

  validates :deploy_key_id, presence: true
  validates :deploy_key_id, uniqueness: { scope: [ :repo_id ], message: 'Already exists in the repository' }

  validates :repo_id, presence: true

  def create_team_log(action, team, current_user, key = nil)
    return if action.blank? || team.blank? || current_user.blank?

    actions = {
      enable: TeamLog::ENABLE_DEPLOY_KEY,
      disable: TeamLog::STOP_DEPLOY_KEY,
      destroy: TeamLog::REMOVE_REPO_from_DEPLOY_KEY,
      create: TeamLog::ADD_REPO_TO_DEPLOY_KEY
    }
    action_number = actions[action.to_sym]
    return if action_number.blank?

    key ||= deploy_key
    return if key.blank?

    TeamLog.add_log(
      current_user,
      key,
      team,
      action_number,
      key.title,
      repo.name_with_namespace,
      repo
    )
  end
end
