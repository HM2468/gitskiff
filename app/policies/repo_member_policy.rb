# Repo members. An Admin (Repo Admin and above) manages the members below
# Admin — granting up to Repo Maintainer, and changing or removing only
# records below Admin — unless they own the repository: an Owner grants,
# changes and removes any level. Everyone may change or remove their own
# record (never above the ceiling). Owner records are ownership itself: granting it
# (creating an owner record, promoting to owner) is an owner's transfer or a
# super admin's; changing or removing an existing owner record is that
# owner's own transfer or a super admin's — no admin, and no other owner,
# demotes an owner.
class RepoMemberPolicy < ApplicationPolicy
  attr_reader :user, :member

  def initialize(user, member)
    super
    @user = user
    @member = member
    @repo = member.repo
  end

  def create!
    return grant_ownership? if owner_level?(member.access_level)

    admin_of_repo? && within_grant_ceiling?
  end

  def update!
    return own_owner_record? if stored_owner?
    return grant_ownership? if owner_level?(member.access_level)

    admin_of_repo? && within_grant_ceiling? && manages_stored_level?
  end

  def destroy!
    return own_owner_record? if stored_owner?

    admin_of_repo? && manages_stored_level?
  end

  private

  def owner_level?(access_level)
    (RepoMember.access_levels[access_level] || access_level.to_i) >= RepoMember::OWNER
  end

  # The level saved in the database, whatever the record was changed to since
  def stored_owner?
    owner_level?(member.access_level_in_database)
  end

  def grant_ownership?
    super_admin? || (@user.present? && @user.owns_repo?(@repo))
  end

  def own_owner_record?
    super_admin? || (@user.present? && member.user_id == @user.id)
  end

  def super_admin?
    @user.present? && @user.super_admin?
  end

  def admin_of_repo?
    @user.present? && @user.can_admin_repo?(@repo)
  end

  # A record saved at Repo Admin is the Owner's to change or remove — or its
  # holder's own — never a fellow Admin's
  def manages_stored_level?
    return true if (RepoMember.access_levels[member.access_level_in_database] || 0) < RepoMember::ADMIN

    super_admin? || @user.owns_repo?(@repo) || member.user_id == @user.id
  end

  # An Admin grants up to Repo Maintainer; the repository's Owner any level
  def within_grant_ceiling?
    return true if @user.owns_repo?(@repo)

    (RepoMember.access_levels[member.access_level] || member.access_level.to_i) <= RepoMember::MAINTAINER
  end
end
