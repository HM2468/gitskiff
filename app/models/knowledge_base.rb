# frozen_string_literal: true

# KnowledgeBase - system Git repository backing a Team Knowledge Base wiki space.
# Uses STI on the repos table (type = 'KnowledgeBase').
# Invisible to all standard Repo queries; access only via KnowledgeBase.all or Team#knowledge_base.
# == Schema Information
#
# Table name: repos(Repositories)
#
#  id                 :integer          not null, primary key
#  archived           :boolean          default(FALSE), not null
#  bits               :integer          default(831), not null
#  come_from          :string
#  default_branch     :string
#  description        :text
#  disk_path          :string(540)
#  forks_count        :integer          default(0)
#  homepage           :string
#  import_url         :string           default("")
#  lang_stats         :text
#  last_activity_at   :datetime
#  last_push_at       :datetime
#  min_pr_reviewers   :integer          default(1), not null
#  name               :string
#  name_new           :string
#  path               :string
#  path_new           :string
#  pr_merge_option    :string           default("merge"), not null
#  repo_size          :integer          default(0), not null
#  storages           :string
#  type               :string(64)
#  visibility         :string(16)       default("public"), not null
#  webhook_count      :integer          default(0), not null
#  created_at         :datetime
#  updated_at         :datetime
#  creator_id         :integer
#  lang_id            :integer          default(0)
#  namespace_id       :integer
#  parent_id          :integer          default(0), not null
#  pool_repository_id :bigint(8)
#  root_id            :integer
#  team_id            :integer          default(0), not null
#
# Indexes
#
#  idx_repos_bits                                    (bits)
#  idx_repos_created_parent                          (created_at,parent_id)
#  idx_repos_creator                                 (creator_id)
#  idx_repos_disk_path                               (disk_path)
#  idx_repos_import_url                              (import_url)
#  idx_repos_ns                                      (namespace_id)
#  idx_repos_ns_created                              (namespace_id,created_at)
#  idx_repos_parent_created                          (parent_id,created_at)
#  idx_repos_parent_visibility_lang_id_last_push_at  (parent_id,visibility,lang_id,last_push_at)
#  idx_repos_parent_visibility_last_push_at          (parent_id,visibility,last_push_at)
#  idx_repos_path_ns_ci                              (namespace_id, lower((path)::text))
#  idx_repos_pool_repository_id                      (pool_repository_id)
#  idx_repos_root_id_created                         (root_id,created_at)
#  idx_repos_team                                    (team_id)
#  idx_repos_type                                    (type)
#  uq_repos_ns_name_new                              (namespace_id,name_new) UNIQUE
#  uq_repos_ns_path_new                              (namespace_id,path_new) UNIQUE
#  uq_repos_path_ns                                  (path,namespace_id) UNIQUE
#
class KnowledgeBase < Repo
  # Prevent KnowledgeBase records from leaking into Repo queries
  default_scope { where(type: 'KnowledgeBase') }

  validates :team_id, presence: true

  # Create or find the system wiki repo for a team.
  def self.init_for_team(team, creator)
    return team.knowledge_base if team.knowledge_base.present?

    create!(
      name:         "#{team.path}.kb",
      path:         "#{team.path}.kb",
      namespace:    team,
      team_id:      team.id,
      creator_id:   creator.id,
      visibility:   PRIVATE
    )
  rescue ActiveRecord::RecordNotUnique
    team.knowledge_base
  end
end
