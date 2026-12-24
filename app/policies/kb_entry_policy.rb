# frozen_string_literal: true

class KbEntryPolicy < ApplicationPolicy
  attr_reader :user, :kb_entry, :team

  def initialize(user, kb_entry)
    @user        = user
    @kb_entry    = kb_entry
    @team        = kb_entry.team
  end

  def update!
    return Pundit.policy(user, team).update_wiki! { is_owner? } if team.present?
    false
  end

  def destroy!
    return Pundit.policy(user, team).destroy_wiki! { is_owner? } if team.present?
    false
  end

  def setting_auth!
    return Pundit.policy(user, team).setting_wiki! { is_owner? } if team.present?
    false
  end

  private

  def is_owner?
    user.present? && user.id == kb_entry.creator_id
  end
end
