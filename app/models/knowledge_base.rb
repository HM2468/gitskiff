# frozen_string_literal: true

# Legacy STI discriminator for local Git-backed KB rows; no longer created.
# Uses STI on the repos table (type = 'KnowledgeBase').
# Kept so old local rows remain loadable until an explicit database rebuild.
# == Schema Information
#
# Table name: repos(Repositories)
#
#  id                 :integer          not null, primary key
#  archived           :boolean          default(FALSE), not null
#  bits               :integer          default(827), not null
#  come_from          :string
#  default_branch     :string
#  description        :text
#  disk_path          :string(540)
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
#  team_id            :integer          default(0), not null
#
# Indexes
#
#  idx_repos_bits                                    (bits)
#  idx_repos_creator                                 (creator_id)
#  idx_repos_disk_path                               (disk_path)
#  idx_repos_import_url                              (import_url)
#  idx_repos_ns                                      (namespace_id)
#  idx_repos_ns_created                              (namespace_id,created_at)
#  idx_repos_path_ns_ci                              (namespace_id, lower((path)::text))
#  idx_repos_team                                    (team_id)
#  idx_repos_type                                    (type)
#  uq_repos_ns_name_new                              (namespace_id,name_new) UNIQUE
#  uq_repos_ns_path_new                              (namespace_id,path_new) UNIQUE
#  uq_repos_path_ns                                  (path,namespace_id) UNIQUE
#
class KnowledgeBase < Repo
  # Repo's default scope narrows to non-system types, which this subclass would
  # inherit and then contradict, matching nothing. Drop that condition and restate
  # this type — unscoping alone would also discard Rails' own STI condition.
  default_scope { unscope(where: :type).where(type: 'KnowledgeBase') }

end
