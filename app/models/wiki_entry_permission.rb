# frozen_string_literal: true

# WikiEntryPermission — per-entry access control record.
# Replaces DocAuthority (node_id -> entry_id, target_type/target_id unchanged).
# == Schema Information
#
# Table name: wiki_entry_permissions
#
#  id                           :bigint(8)        not null, primary key
#  access_level                 :string           default("none")
#  target_type                  :string(191)
#  created_at                   :datetime         not null
#  updated_at                   :datetime         not null
#  entry_id(FK -> wiki_entries) :integer          not null
#  target_id                    :integer
#  team_id                      :integer          default(0), not null
#
# Indexes
#
#  index_wiki_entry_perms_on_entry_target          (entry_id,target_type,target_id)
#  index_wiki_entry_perms_on_target                (target_type,target_id)
#  index_wiki_entry_perms_on_team_id_and_entry_id  (team_id,entry_id)
#
class WikiEntryPermission < ActiveRecord::Base
  enum :access_level, { none: 'none', read: 'read', write: 'write' }, prefix: :access

  belongs_to :target, polymorphic: true,
             foreign_key: :target_id, foreign_type: :target_type
  belongs_to :wiki_entry, foreign_key: :entry_id

  scope :user_permissions, ->(user) { where(target_type: 'User', target_id: user.id) }
  scope :access_read,      ->       { where(access_level: [ 'read', 'write' ]) }
  scope :repo_permissions, ->(user) do
    where(target_type: 'Repo')
      .joins("INNER JOIN repos ON repos.id = wiki_entry_permissions.target_id AND repos.creator_id = #{user.id}")
  end

  def repo_type? = target_type == 'Repo'
  def user_type? = target_type == 'User'
end
