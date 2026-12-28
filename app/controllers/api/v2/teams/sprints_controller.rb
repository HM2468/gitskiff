# frozen_string_literal: true

# Team sprints. Same services and permissions as the Web Teams::SprintsController:
# non-members get 404 (TeamScoped), members without the sprint permission 403.
# Start / complete / reopen stay Web-only.
class Api::V2::Teams::SprintsController < Api::V2::BaseController
  include Api::V2::TeamScoped

  requires_scope 'team:read'
  requires_scope 'team:write', only: %i[create update destroy]

  STATUSES = Sprints::ListService::SUB_SCOPES

  # GET /api/v2/teams/:team_namespace/sprints
  # Active first, then planned (soonest first), then completed (latest first)
  def index
    status = params[:status].presence || 'all'
    return invalid_enum(:status, STATUSES) unless STATUSES.include?(status)

    resp = Sprints::ListService.new(@team, current_user, { sub: status }).call
    return render_service_error(resp) unless resp.success?

    render_collection(resp.payload[:sprints], as: :sprint)
  end

  # GET /api/v2/teams/:team_namespace/sprints/:id
  def show
    resp = Sprints::ShowService.new(@team, current_user, { id: params[:id] }).call
    return render_service_error(resp) unless resp.success?

    render_resource(resp.payload[:sprint], as: :sprint, with_traits: :detail)
  end

  # POST /api/v2/teams/:team_namespace/sprints
  def create
    return validation_failed('title is required', { title: [ 'is missing' ] }) if params[:title].blank?

    attrs, errors = sprint_params
    return validation_failed('Invalid parameters', errors) if errors.any?

    resp = Sprints::CreateService.new(@team, current_user, { sprint: attrs }).call
    return render_service_error(resp) unless resp.success?

    sprint = resp.payload[:sprint]
    render_created(sprint, as: :sprint, with_traits: :detail,
                           location: api_v2_team_sprint_url(params[:team_namespace], sprint.id))
  end

  # PATCH /api/v2/teams/:team_namespace/sprints/:id
  def update
    if params.key?(:title) && params[:title].blank?
      return validation_failed('title cannot be blank', { title: [ 'is blank' ] })
    end

    attrs, errors = sprint_params
    return validation_failed('Invalid parameters', errors) if errors.any?

    resp = Sprints::UpdateService.new(@team, current_user, { id: params[:id], sprint: attrs }).call
    return render_service_error(resp) unless resp.success?

    render_resource(resp.payload[:sprint], as: :sprint, with_traits: :detail)
  end

  # DELETE /api/v2/teams/:team_namespace/sprints/:id
  # Tickets of the sprint move back to the backlog (same as the Web delete)
  def destroy
    resp = Sprints::DestroyService.new(@team, current_user, { id: params[:id] }).call
    return render_service_error(resp) unless resp.success?

    head :no_content
  end

  private

  # Only the keys present in the body => [attrs, errors]. Dates are
  # YYYY-MM-DD (null clears them); anything else would be cast to nil silently.
  def sprint_params
    attrs = params.permit(*Sprints::CreateService::ATTRIBUTES).to_h.symbolize_keys
    errors = %i[start_date end_date].each_with_object({}) do |key, acc|
      Date.iso8601(attrs[key].to_s) if attrs[key].present?
    rescue Date::Error
      acc[key] = [ 'must be a date (YYYY-MM-DD)' ]
    end
    [ attrs, errors ]
  end
end
