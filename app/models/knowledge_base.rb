# frozen_string_literal: true

# KnowledgeBase - system Git repository backing a Team Knowledge Base wiki space.
# Uses STI on the repos table (type = 'KnowledgeBase').
# Invisible to all standard Repo queries; access only via KnowledgeBase.all or Team#knowledge_base.
# == Schema Information
#
# Table name: repos(Repositories)
#
#  id                  :integer          not null, primary key
#  bits                :integer          default(3199), not null
#  come_from           :string(191)
#  default_branch      :string(191)
#  description         :text
#  disk_path           :string(540)
#  forks_count         :integer          default(0)
#  homepage            :string(191)
#  hook_password       :string(255)
#  hook_result         :string(255)
#  hook_url            :string(255)
#  import_url          :string(191)      default("")
#  lang_stats          :text
#  last_activity_at    :datetime
#  last_push_at        :datetime
#  level               :integer          default(0)
#  name                :string(191)
#  name_new            :string(191)
#  origin_url          :string(255)
#  path                :string(191)
#  path_new            :string(191)
#  stars_count         :integer          default(0)
#  status              :string
#  storages            :string(255)
#  ticket_comment      :boolean          default(FALSE)
#  tickets_tracker     :string(191)      default(NULL), not null
#  type                :string(64)
#  visibility          :string(16)       default("public"), not null
#  watches_count       :integer          default(0)
#  created_at          :datetime
#  updated_at          :datetime
#  category_id         :integer          default(0)
#  creator_id          :integer
#  domain_id           :integer          default(1)
#  lang_id             :integer          default(0)
#  namespace_id        :integer
#  parent_id           :integer          default(0), not null
#  pool_repository_id  :bigint(8)
#  root_id             :integer
#  setting_template_id :integer
#  team_id             :integer          default(0), not null
#  template_id         :integer
#  tickets_tracker_id  :string(191)
#
# Indexes
#
#  index_repos_on_bits                                       (bits)
#  index_repos_on_created_at_and_parent_id                   (created_at,parent_id)
#  index_repos_on_creator_id                                 (creator_id)
#  index_repos_on_disk_path                                  (disk_path)
#  index_repos_on_import_url                                 (import_url)
#  index_repos_on_namespace_id                               (namespace_id)
#  index_repos_on_namespace_id_and_created_at                (namespace_id,created_at)
#  index_repos_on_namespace_id_and_name_new                  (namespace_id,name_new) UNIQUE
#  index_repos_on_namespace_id_and_path_new                  (namespace_id,path_new) UNIQUE
#  index_repos_on_parent_id_and_created_at                   (parent_id,created_at)
#  index_repos_on_parent_id_and_visibility_and_last_push_at  (parent_id,visibility,last_push_at)
#  index_repos_on_parent_id_and_visibility_and_stars_count   (parent_id,visibility,stars_count)
#  index_repos_on_parent_public_lang_push                    (parent_id,visibility,lang_id,last_push_at)
#  index_repos_on_parent_public_lang_stars                   (parent_id,visibility,lang_id,stars_count)
#  index_repos_on_path_and_namespace_id                      (path,namespace_id) UNIQUE
#  index_repos_on_pool_repository_id                         (pool_repository_id)
#  index_repos_on_root_id_and_created_at                     (root_id,created_at)
#  index_repos_on_team_id                                    (team_id)
#  index_repos_on_type                                       (type)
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
