class TicketPolicy < ApplicationPolicy
  attr_reader :user, :ticket
  per_interrupt :is_admin!, true, except: [ :create_comment! ]

  ######################################################
  # assignee: Sanm
  ######################################################

  #   :read_ticket
  #   :modify_ticket
  #   :modify_ticket_main
  #   :delete_ticket
  #

  def initialize(user, ticket)
    super
    @user = user
    @ticket = ticket
    @repo = ticket.repo if ticket.in_repo?
    @team = ticket.team if ticket.team_scoped?
  end

  # ------------------------------------------------------------
  FUNC_MAP = {
    read_ticket: :read,
    modify_ticket: :update,
    modify_ticket_main: :update_main,
    delete_ticket: :destroy
  }
  # ------------------------------------------------------------

  # Repo issues answer through RepoPolicy (RepoConcerns::Issue: write access
  # to create / edit, admin access to delete); team tickets through TeamPolicy
  # with the participants as "related to me".
  def read!
    if @repo.present?
      RepoPolicy.new(@user, @repo).read_ticket!
    elsif @team.present?
      TeamPolicy.new(@user, @team).read_ticket! do
        true
      end
    else
      false
    end
  end

  def create_comment!
    return false if user.blank?
    read!
  end

  def update!
    if @repo.present?
      RepoPolicy.new(@user, @repo).update_ticket!
    elsif @team.present?
      TeamPolicy.new(@user, @team).update_ticket! do
        participant?
      end
    else
      false
    end
  end

  def update_main!
    if @repo.present?
      RepoPolicy.new(@user, @repo).update_ticket_main!
    elsif @team.present?
      TeamPolicy.new(@user, @team).update_ticket_main! do
        participant?
      end
    else
      false
    end
  end

  def destroy!
    if @repo.present?
      # Repo admins, or the author while they can still read the repo; the
      # caller's block (CommentPolicy: the comment author) may grant it too
      RepoPolicy.new(@user, @repo).destroy_ticket! do
        return true if repo_issue_author?
        block_given? ? yield : false
      end
    elsif @team.present?
      TeamPolicy.new(@user, @team).destroy_ticket! do
        return true if owner?
        block_given? ? yield : false
      end
    else
      false
    end
  end

  FUNC_MAP.each do |ability_method, policy_method|
    define_method("#{ability_method}!".to_sym) { send("#{policy_method}!".to_sym) }
  end

  protected
  def participant?
    @user.present? && @ticket.participant_ids.include?(@user.id)
  end

  def owner?
    @user.present? && @user.id == @ticket.author_id
  end

  # The author of a repo issue who has not lost access: still reads the repo
  # and is not locked by the team
  def repo_issue_author?
    return false unless owner? && RepoPolicy.new(@user, @repo).read_ticket?

    !(@team.present? && @user.team_member(@team)&.active? == false)
  end
end
