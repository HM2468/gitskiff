class TicketPolicy < ApplicationPolicy
  attr_reader :user, :ticket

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
    # A ticket bound to a repository — a personal repository's issues, a team
    # ticket linked to one — answers through the repository; a team ticket
    # without a repository through its team
    @team = ticket.team if ticket.team_scoped?
    @repo = ticket.in_repo? ? ticket.repo : nil
  end

  # ------------------------------------------------------------
  FUNC_MAP = {
    read_ticket: :read,
    modify_ticket: :update,
    modify_ticket_main: :update_main,
    delete_ticket: :destroy
  }
  # ------------------------------------------------------------

  # A bound ticket follows the repository access level (RepoConcerns::Issue):
  # read with Repo Viewer, edit with Repo Developer, delete with Repo
  # Maintainer or as the author while the repository still reads — a team
  # ticket exactly like a personal repository's issue. An unbound team ticket
  # answers through TeamPolicy with the participants as "related to me".
  def read!
    if @repo.present?
      RepoPolicy.new(@user, @repo).read_ticket?
    elsif @team.present?
      TeamPolicy.new(@user, @team).read_ticket?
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
      # Repo maintainers, or the author while they can still read the repo; the
      # caller's block (CommentPolicy: the comment author) may grant it too
      RepoPolicy.new(@user, @repo).destroy_ticket! do
        return true if owner? && RepoPolicy.new(@user, @repo).read_ticket?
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
end
