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
#  idx_repo_key_refs_deploy_key_id_enabled_repo  (deploy_key_id,enabled,repo_id)
#  idx_repo_key_refs_repo_deploy_key_id          (repo_id,deploy_key_id)
#

class RepoKeyRef < ActiveRecord::Base
  belongs_to :repo
  belongs_to :deploy_key

  validates :deploy_key_id, presence: true
  validates :deploy_key_id, uniqueness: { scope: [ :repo_id ], message: 'Already exists in the repository' }

  validates :repo_id, presence: true
end
