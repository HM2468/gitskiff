# == Schema Information
#
# Table name: repo_members(Repo-level members with explicit access level)
#
#  id            :bigint           not null, primary key
#  access_level  :integer          not null
#  expires_at    :datetime
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  invited_by_id :bigint
#  repo_id       :bigint           not null
#  user_id       :bigint           not null
#
# Indexes
#
#  idx_repo_members_repo_access_level  (repo_id,access_level)
#  idx_repo_members_repo_user          (repo_id,user_id) UNIQUE
#  idx_repo_members_user               (user_id)
#
class RepoMember < ActiveRecord::Base
  READER     = 10
  DEVELOPER  = 20
  MAINTAINER = 30
  ADMIN      = 40
  OWNER      = 50

  enum :access_level, {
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
  validate  :owner_without_expiry
  validate  :keep_last_owner, on: :update
  validate  :must_raise_team_derived_level

  before_destroy :forbid_destroying_last_owner

  scope :active, -> { where('expires_at IS NULL OR expires_at > ?', Time.current) }
  scope :owners, -> { where(access_level: OWNER) }

  def expired?
    expires_at.present? && expires_at <= Time.current
  end

  private

  def owner_without_expiry
    return unless level_owner? && expires_at.present?

    errors.add(:expires_at, :present, message: 'cannot be set on an owner membership')
  end

  def keep_last_owner
    return unless access_level_changed? && access_level_was == OWNER
    return if other_owners_exist?

    errors.add(:access_level, :invalid, message: 'cannot demote the last owner of the repo')
  end

  def forbid_destroying_last_owner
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
  # Owner records are exempt — they are the explicit ownership registry
  # (creator auto-enrollment, transfers), not a permission bump.
  def must_raise_team_derived_level
    return if level_owner?
    return unless repo&.team_scoped? && user

    derived = user.repo_role(repo)&.repo_access_level.to_i
    level = self.class.access_levels[access_level].to_i
    return if level > derived

    errors.add(:access_level, :invalid, message: 'is already covered by the user\'s team role')
  end
end
