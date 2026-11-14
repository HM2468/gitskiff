# frozen_string_literal: true

class UserProfilesController < ApplicationController
  before_action :find_user
  before_action :check_profile_visibility

  def show
    # Visible teams
    @teams = visible_teams
    @show_contribution_calendar = SystemSetting.get(:general, :show_contribution_calendar)

    # Context team (if accessed from team context)
    @context_team = find_context_team if params[:team_context].present?
  end

  def events
    # User public events (filtered by permissions)
    prev_id = params[:prev_id]
    limit   = (params[:limit] || 20).to_i.clamp(1, 50)

    events_scope = visible_events.recent_id
    events_scope = calendar.on_day(params[:date]).recent_id if params[:date].present?
    events_scope = events_scope.where('events.id < ?', prev_id.to_i) if prev_id.present?
    events = events_scope.limit(limit)
    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )

    @events = EventSerializer.new(
      events, params: { current_user: }
    ).as_json.map(&:deep_symbolize_keys)
    @events.each { |event| event[:created_at] = event[:created_at].to_time.in_time_zone(calendar.timezone).iso8601 }

    response.set_header('X-Events-Prev-Id', @events.last&.dig(:id).to_s)
    response.set_header('X-Events-Has-More', (@events.length >= limit).to_s)

    render partial: 'events/list', layout: false
  rescue ArgumentError, Date::Error
    render json: { error: 'Invalid date or timezone' }, status: :unprocessable_entity
  end

  def contribution_calendar
    return head :not_found unless SystemSetting.get(:general, :show_contribution_calendar)
    render json: calendar.call
  rescue ArgumentError
    render json: { error: 'Invalid timezone' }, status: :unprocessable_entity
  end

  def contribution_years
    return head :not_found unless SystemSetting.get(:general, :show_contribution_calendar)
    render json: { years: calendar.years }
  rescue ArgumentError
    render json: { error: 'Invalid timezone' }, status: :unprocessable_entity
  end

  private

  def find_user
    @user = User.find_by!(username: params[:username])
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  def check_profile_visibility
    # User profile visibility check
    # Currently defaults to public
  end

  def visible_teams
    # Teams have no public/private concept of their own — membership is the
    # only signal, so a stranger simply sees every team the profile belongs to.
    @user.teams
  end

  def visible_events
    @visible_events ||= Activities::VisibleScope.new(current_user, author: @user).resolve
  end

  def calendar
    @calendar ||= Activities::ContributionCalendar.new(visible_events, year: params[:year], timezone: params[:timezone])
  end

  def find_context_team
    # Extract team context from params
    team_path = params[:team_context]
    return nil if team_path.blank?

    Team.find_by(complete_path: team_path) || Team.find_by(path: team_path)
  end
end
