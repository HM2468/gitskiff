class RepoMemberPolicy < ApplicationPolicy
  attr_reader :user, :member

  def initialize(user, member)
    super
    @user = user
    @member = member
    @repo = member.repo
  end

  def create!
    manage_level!(member.access_level)
  end

  def update!
    # Touching an owner record, or promoting to owner, is owner-only.
    return owner_of_repo? if member.level_owner? || member.access_level_was.to_i >= RepoMember::OWNER

    manage_level!(member.access_level)
  end

  def destroy!
    return owner_of_repo? if member.level_owner?

    admin_of_repo?
  end

  private

  # Admins manage members up to their own tier; only owners hand out ownership.
  def manage_level!(access_level)
    level = RepoMember.access_levels[access_level] || access_level.to_i
    return owner_of_repo? if level >= RepoMember::OWNER

    admin_of_repo?
  end

  def admin_of_repo?
    @user.present? && @user.can_admin_repo?(@repo)
  end

  def owner_of_repo?
    @user.present? && @user.owns_repo?(@repo)
  end
end
