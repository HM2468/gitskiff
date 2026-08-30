# frozen_string_literal: true

class WikiEntryPolicy < ApplicationPolicy
  attr_reader :user, :wiki_entry, :team

  def initialize(user, wiki_entry)
    @user        = user
    @wiki_entry  = wiki_entry
    @team        = wiki_entry.team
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
    user.present? && user.id == wiki_entry.creator_id
  end
end
