# frozen_string_literal: true

class TeamSprintsController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'sprints' }

  def index
    @sub = Sprints::ListService::SUB_SCOPES.include?(params[:sub].to_s) ? params[:sub].to_s : 'all'
    list_params = params.merge(per_page: per_page_param(default: PAGE_SIZE_MD, max: PAGE_SIZE_MD))
    render_service(Sprints::ListService.new(@team, current_user, list_params).call) do |payload|
      @sprints = payload[:sprints]
      @phase_counts = payload[:phase_counts]
      @planned_sprints = payload[:planned_sprints]
      @new_sprint = payload[:new_sprint]
      @can_create = payload[:can_create]
      @can_update = payload[:can_update]
      @can_destroy = payload[:can_destroy]
    end
  end

  def new
    render_form_service(Sprints::FormService.new(@team, current_user).call)
  end

  def create
    respond_with_mutation(Sprints::CreateService.new(@team, current_user, sprint: sprint_params).call)
  end

  def show
    render_service(Sprints::ShowService.new(@team, current_user, id: params[:id], page: params[:page]).call) do |payload|
      @sprint = payload[:sprint]
      @tickets = payload[:tickets]
      @phase_counts = payload[:phase_counts]
      @planned_sprints = payload[:planned_sprints]
      @can_update = payload[:can_update]
      @can_destroy = payload[:can_destroy]
    end
  end

  def update
    response = Sprints::UpdateService.new(@team, current_user, id: params[:id], sprint: sprint_params).call
    # The show page edits title / description / plan dates inline via fetch with
    # Accept: application/json; no HTML form targets this action anymore.
    if request.format.json?
      if response.success?
        render json: { message: response.message }
      else
        render json: { error: response.message }, status: response.http_status || 422
      end
    else
      respond_with_mutation(response)
    end
  end

  def destroy
    response = Sprints::DestroyService.new(@team, current_user, id: params[:id]).call
    redirect_to team_home_sprints_path(team_path), response.success? ? { notice: response.message } : { alert: response.message }
  end

  def planning
    @sub = 'planning'
    list_params = params.merge(per_page: per_page_param(default: PAGE_SIZE_LG))
    render_service(Sprints::PlanningService.new(@team, current_user, list_params).call) do |payload|
      @backlog_tickets = payload[:backlog_tickets]
      @ticket_highlights = ticket_headlines(@team, @backlog_tickets)
      @sprints = payload[:sprints]
      @selected_sprint = payload[:selected_sprint]
      @filter_options = payload[:filter_options]
      @can_move = payload[:can_move]
      @can_create = payload[:can_create]
    end
  end

  def move_tickets
    resp = Sprints::MoveTicketsService.new(@team, current_user,
                                           ticket_ids: params[:ticket_ids],
                                           sprint_id: params[:sprint_id]).call
    # The planning page fetches with Accept: application/json; the sprint
    # row action submits a form and expects a redirect back.
    if request.format.json?
      if resp.success?
        render json: { message: resp.message, moved: resp.payload[:moved_count] }
      else
        render json: { error: resp.message }, status: resp.http_status || 422
      end
    elsif resp.success?
      redirect_back fallback_location: team_home_sprints_path(team_path), notice: resp.message
    else
      redirect_back fallback_location: team_home_sprints_path(team_path), alert: resp.message
    end
  end

  def start
    respond_with_transition(Sprints::StartService.new(@team, current_user, id: params[:id]).call)
  end

  def complete
    respond_with_transition(Sprints::CompleteService.new(@team, current_user,
                                                         id: params[:id],
                                                         rollover_sprint_id: params[:rollover_sprint_id]).call)
  end

  def reopen
    respond_with_transition(Sprints::ReopenService.new(@team, current_user, id: params[:id]).call)
  end

  private

  def sprint_params
    params.require(:sprint).permit(:title, :description, :start_date, :end_date)
  end

  def render_service(response)
    return render_error(response) unless response.success?

    yield response.payload
  end

  def render_form_service(response)
    return render_error(response) unless response.success?

    @sprint = response.payload[:sprint]
  end

  def respond_with_mutation(response)
    if response.success?
      redirect_to team_sprint_path(team_path, response.payload[:sprint]), notice: response.message
    else
      redirect_back fallback_location: team_home_sprints_path(team_path), alert: response.message
    end
  end

  def respond_with_transition(response)
    if response.success?
      redirect_back fallback_location: team_home_sprints_path(team_path), notice: response.message
    else
      redirect_back fallback_location: team_home_sprints_path(team_path), alert: response.message
    end
  end

  def render_error(response)
    case response.http_status
    when 403 then render_403
    when 404 then render_404
    else render plain: response.message, status: response.http_status || 422
    end
  end

  def team_path
    @team.complete_path.presence || @team.path
  end
end
