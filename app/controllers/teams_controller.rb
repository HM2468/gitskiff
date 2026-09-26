# frozen_string_literal: true

class TeamsController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team, only: %i[show]
  before_action :authorize_team_member!, only: %i[show]
  before_action :authorize_team_creation!, only: %i[new create]

  def new
    @team = Team.new
    load_selected_owner
  end

  def create
    @team = Team.new(team_params)

    begin
      team, = Teams::BaseService.create_team(current_user, { team: team_params.to_h.symbolize_keys })
      redirect_to team_home_path(team.complete_path), notice: t('teams.new.created')
    rescue ActiveRecord::RecordInvalid => e
      @team = e.record.is_a?(Team) ? e.record : @team
      @team.errors.add(:base, e.record.errors.full_messages.to_sentence) unless e.record.is_a?(Team)
      flash.now[:alert] = @team.errors.full_messages.to_sentence
      load_selected_owner
      render :new, status: :unprocessable_entity
    rescue => e
      @team.errors.add(:base, e.message)
      flash.now[:alert] = e.message
      load_selected_owner
      render :new, status: :unprocessable_entity
    end
  end

  def possible_names
    ns = params[:ns].presence || params[:path]
    available, message, code = Namespace.validate_route_path(ns.to_s.strip)

    render json: { available:, message:, code: }
  end

  # GET /:id
  def show
    @tab = team_dashboard_tab
    policy_scope = TeamPolicy::Scope.new(current_user, @team)
    @repos = policy_scope.resolve_repos.includes(:namespace).order(updated_at: :desc)
    @tickets = policy_scope.resolve_tickets.includes(:ticket_state, :repo, :assignee).order(updated_at: :desc)

    @stats = {
      knowledge_base: @team.knowledge_base.present? ? 1 : 0,
      repos: @repos.unscope(:order).count,
      sprints: team_sprints_count,
      tickets: @tickets.unscope(:order).count,
      members: @team.all_team_members.where(active: true).count
    }

    @ticket_state_counts = @tickets.unscope(:order).joins(:ticket_state).group('ticket_states.phase').count
    @recent_repos = @repos.limit(6)
    @recent_tickets = @tickets.limit(6)
    @recent_members = @team.all_team_members.includes(:user, :team_role).order(updated_at: :desc).limit(6)
    @knowledge_base_repo = @team.knowledge_base
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  # GET /teams
  def index
    teams = current_user.teams.reorder(updated_at: :desc).page(page_param).per(per_page_param)
    render json: {
      items: TeamSerializer.new(teams).as_json.map(&:deep_stringify_keys)
    }
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_member!
    return if @team.member(current_user)&.active? || current_user&.super_admin?

    render_403
  end

  def authorize_team_creation!
    render_403 unless Team.creatable_by?(current_user)
  end

  def team_dashboard_tab
    tab = params[:tab].to_s
    %w[overview repos tickets knowledge_base sprints members settings].include?(tab) ? tab : 'overview'
  end

  def team_sprints_count
    return @team.sprints.count if @team.respond_to?(:sprints)
    0
  end

  def load_selected_owner
    @selected_owner = User.active.find_by(id: @team.owner_id) || current_user
  end

  def team_params
    params.require(:team).permit(:name, :path, :description, :owner_id)
  end
end
