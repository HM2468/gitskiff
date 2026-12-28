# == Schema Information
#
# Table name: repo_members(Repo-level members with explicit access level)
#
#  id            :bigint(8)        not null, primary key
#  access_level  :integer          not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  invited_by_id :bigint(8)
#  repo_id       :bigint(8)        not null
#  user_id       :bigint(8)        not null
#
# Indexes
#
#  idx_repo_members_repo_access_level  (repo_id,access_level)
#  idx_repo_members_repo_user          (repo_id,user_id) UNIQUE
#  idx_repo_members_user               (user_id)
#
class RepoMember < ActiveRecord::Base
  # The six repository tiers (docs/design/repo_permissions.md). No access is
  # "no access": a team role holds it (the contractor), a repo_members record
  # never does — it is the absence of a record
  NO_ACCESS  = 0
  READER     = 10
  DEVELOPER  = 20
  MAINTAINER = 30
  ADMIN      = 40
  OWNER      = 50

  enum :access_level, {
    none:       NO_ACCESS,
    reader:     READER,
    developer:  DEVELOPER,
    maintainer: MAINTAINER,
    admin:      ADMIN,
    owner:      OWNER
  }, prefix: :level

  belongs_to :repo
  belongs_to :user
  belongs_to :invited_by, class_name: 'User', optional: true

  validates :user_id, uniqueness: { scope: :repo_id }
  validate  :keep_last_owner, on: :update
  validate  :must_raise_team_derived_level
  validate  :must_grant_access

  before_destroy :forbid_destroying_last_owner

  scope :owners, -> { where(access_level: OWNER) }

  private

  # The last-owner guards keep a personal repository owned. A team
  # repository's Owner comes from the team owner role, so its Owner records
  # are plain grants that may go
  def keep_last_owner
    return if repo&.team_scoped?
    # access_level_was is the enum label ("owner"), not the integer
    return unless access_level_changed? && self.class.access_levels[access_level_was] == OWNER
    return if other_owners_exist?

    errors.add(:access_level, :invalid, message: 'cannot demote the last owner of the repo')
  end

  def forbid_destroying_last_owner
    # A repository deletion destroys its membership rows as part of the
    # parent association cleanup. The last-owner guard applies to removing an
    # owner while the repo remains, not to deleting the repo itself.
    return if destroyed_by_association.present?
    return if repo&.team_scoped?
    return unless level_owner?
    return if other_owners_exist?

    errors.add(:base, 'cannot remove the last owner of the repo')
    throw :abort
  end

  def other_owners_exist?
    self.class.owners.where(repo_id:).where.not(id:).exists?
  end

  # Effective level is max(team-derived, repo member): a record at or below
  # the user's team-derived level would never take effect, so reject it.
  # Owner records are exempt — granting Owner is the repository Owner's call
  # and the team owner role already holds it.
  def must_raise_team_derived_level
    return if level_owner?
    return unless repo&.team_scoped? && user

    derived = user.repo_role(repo)&.repo_access_level.to_i
    level = self.class.access_levels[access_level].to_i
    return if level > derived

    errors.add(:access_level, :invalid, message: 'is already covered by the user\'s team role')
  end

  # A membership record grants access: No access (0) is never stored —
  # remove the member instead
  def must_grant_access
    errors.add(:access_level, :invalid, message: 'cannot be No access: remove the member instead') if level_none?
  end
end
