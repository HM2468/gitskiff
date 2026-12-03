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
    # A team ticket belongs to its team, bound to a repository or not; a
    # personal-repository issue belongs to its repository
    @team = ticket.team if ticket.team_scoped?
    @repo = ticket.repo unless @team
  end

  # ------------------------------------------------------------
  FUNC_MAP = {
    read_ticket: :read,
    modify_ticket: :update,
    modify_ticket_main: :update_main,
    delete_ticket: :destroy
  }
  # ------------------------------------------------------------

  # Team tickets answer through TeamPolicy with the participants as "related
  # to me"; whoever may read the issues of the repository a team ticket is
  # bound to may read it too (a public repository, its outside members).
  # Personal-repository issues answer through RepoPolicy (RepoConcerns::Issue:
  # write access to create / edit, admin access to delete).
  def read!
    if @team.present?
      TeamPolicy.new(@user, @team).read_ticket? || bound_repo_readable?
    elsif @repo.present?
      RepoPolicy.new(@user, @repo).read_ticket!
    else
      false
    end
  end

  def create_comment!
    return false if user.blank?
    read!
  end

  def update!
    if @team.present?
      TeamPolicy.new(@user, @team).update_ticket! do
        participant?
      end
    elsif @repo.present?
      RepoPolicy.new(@user, @repo).update_ticket!
    else
      false
    end
  end

  def update_main!
    if @team.present?
      TeamPolicy.new(@user, @team).update_ticket_main! do
        participant?
      end
    elsif @repo.present?
      RepoPolicy.new(@user, @repo).update_ticket_main!
    else
      false
    end
  end

  def destroy!
    if @team.present?
      TeamPolicy.new(@user, @team).destroy_ticket! do
        return true if owner?
        block_given? ? yield : false
      end
    elsif @repo.present?
      # Repo maintainers, or the author while they can still read the repo; the
      # caller's block (CommentPolicy: the comment author) may grant it too
      RepoPolicy.new(@user, @repo).destroy_ticket! do
        return true if repo_issue_author?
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

  # The author of a personal-repository issue who still reads the repo
  def repo_issue_author?
    owner? && RepoPolicy.new(@user, @repo).read_ticket?
  end

  def bound_repo_readable?
    @ticket.in_repo? && @ticket.repo.present? && RepoPolicy.new(@user, @ticket.repo).read_ticket?
  end
end
