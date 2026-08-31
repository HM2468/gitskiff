# frozen_string_literal: true

class TeamSprintsController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'sprints' }

  def index
    @sub = params[:sub].presence || 'active'
    render_service(Sprints::ListService.new(@team, current_user, params).call) do |payload|
      @sprints = payload[:sprints]
      @can_create = payload[:can_create]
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
      @can_update = payload[:can_update]
      @can_destroy = payload[:can_destroy]
    end
  end

  def edit
    render_form_service(Sprints::FormService.new(@team, current_user, id: params[:id]).call)
  end

  def update
    respond_with_mutation(Sprints::UpdateService.new(@team, current_user, id: params[:id], sprint: sprint_params).call)
  end

  def destroy
    response = Sprints::DestroyService.new(@team, current_user, id: params[:id]).call
    redirect_to team_dashboard_sprints_path(team_path), response.success? ? { notice: response.message } : { alert: response.message }
  end

  private

  def sprint_params
    params.require(:sprint).permit(:title, :description, :start_date, :end_date, :status)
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
      redirect_back fallback_location: team_dashboard_sprints_path(team_path), alert: response.message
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
