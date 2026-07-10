# frozen_string_literal: true

class WikiSpacePolicy < ApplicationPolicy
  attr_reader :user, :wiki_space, :wiki_entry, :team, :repo

  def initialize(user, wiki_space)
    super
    @user        = user
    @wiki_space  = wiki_space
    @wiki_entry  = wiki_space.wiki_entry
    @team        = wiki_space.team if wiki_space.team_id.to_i > 0
    @repo        = wiki_space.repo if wiki_space.repo_id.to_i > 0
  end

  def read!
    return true if wiki_space.all_public?
    check = -> { is_owner? || (wiki_entry.present? && wiki_entry.can_read?(user)) }
    if repo.present? && wiki_space.repo_wiki?
      Pundit.policy(user, repo).read_wiki! { check.call }
    elsif team.present?
      Pundit.policy(user, team).read_wiki! { check.call }
    else
      check.call
    end
  end
  alias :read_wiki! :read!

  def update!
    check = -> { is_owner? || (wiki_entry.present? && wiki_entry.can_write?(user)) }
    if repo.present? && wiki_space.repo_wiki?
      Pundit.policy(user, repo).write_wiki! { check.call }
    elsif team.present?
      Pundit.policy(user, team).update_wiki! { check.call }
    else
      check.call
    end
  end
  alias :write_wiki! :update!

  def destroy!
    if repo.present? && wiki_space.repo_wiki?
      Pundit.policy(user, repo).destroy_wiki! { is_owner? }
    elsif team.present?
      Pundit.policy(user, team).destroy_wiki! { is_owner? }
    else
      is_owner?
    end
  end

  private

  def is_owner?
    user.present? && user.id == wiki_space.creator_id
  end
end
