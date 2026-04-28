class TicketPolicy < ApplicationPolicy
  attr_reader :user, :ticket
  per_interrupt :is_admin!, true, except: [ :create_note! ]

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
    @team = ticket.team if ticket.in_team?
    @project = ticket.project if ticket.in_project?
  end

  # ------------------------------------------------------------
  FUNC_MAP = {
    read_ticket: :read,
    modify_ticket: :update,
    modify_ticket_main: :update_main,
    delete_ticket: :destroy
  }
  # ------------------------------------------------------------

  def read!
    security_hole_check = lambda do
      return false unless @user.is_a?(User)
      return true if @team && @user.in_the_team?(@team)
      @repo.has_member?(@user) || participant?
    end

    if @repo.present?
      return security_hole_check.call if ticket.security_hole? && @repo.visibility_public?
      return true if repo_policy(:read_ticket!)
      @project.present? && project_policy!(:read_ticket!)
    elsif @team.present?
      if @project.present?
        project_policy!(:read_ticket!)
      else
        TeamPolicy.new(@user, @team).read_ticket! do
          true
        end
      end
    else
      false
    end
  end

  def create_note!
    if @repo.present? && @ticket.present? && (@repo.team.blank? || !@repo.team.has_member?(user)) && !@repo.ticket_comment && (@ticket.is_closed? || @ticket.is_rejected?)
      raise Pundit::Error, 'Comment function of the current ticket has been closed'
    end
    return false if user.blank?
    read!
  end

  def update!
    if @repo.present?
      return true if repo_policy(:update_ticket!)
      @project.present? && project_policy!(:update_ticket!)
    elsif @team.present?
      if @project.present?
        project_policy!(:update_ticket!)
      else
        TeamPolicy.new(@user, @team).update_ticket! do
          participant?
        end
      end
    else
      false
    end
  end

  def update_main!
    if @repo.present?
      return true if repo_policy(:update_ticket_main!)
      @project.present? && project_policy!(:update_ticket_main!)
    elsif @team.present?
      if @project.present?
        project_policy!(:update_ticket_main!)
      else
        TeamPolicy.new(@user, @team).update_ticket_main! do
          participant?
        end
      end
    else
      false
    end
  end

  def destroy!
    if @repo.present?
      return true if @repo.visibility_public? && owner?
      RepoPolicy.new(@user, @repo).destroy_ticket! do
        return true if owner?
        block_given? ? yield : false
      end
    elsif @team.present?
      if @project.present?
        ProjectPolicy.new(@user, @project).destroy_ticket! do
          return true if owner?
          block_given? ? yield : false
        end
      else
        TeamPolicy.new(@user, @team).destroy_ticket! do
          return true if owner?
          block_given? ? yield : false
        end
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

  def repo_policy(action)
    return true if action == :update_ticket_main! && @repo.visibility_public? && participant?
    RepoPolicy.new(@user, @repo).send(action) do
      if action == :update_ticket!
        participant? && @user.in_the_team?(@team)
      else
        participant?
      end
    end
  end

  def project_policy!(action)
    ProjectPolicy.new(@user, @project).send(action) do
      if action == :update_ticket!
        participant? && @user.in_the_team?(@team)
      else
        participant?
      end
    end
  end
end
