# frozen_string_literal: true

class UserProfilesController < ApplicationController
  before_action :find_user
  before_action :check_profile_visibility

  def show
    # Visible teams
    @teams = visible_teams

    # Context team (if accessed from team context)
    @context_team = find_context_team if params[:team_context].present?
  end

  def events
    # User public events (filtered by permissions)
    prev_id = params[:prev_id]
    limit   = (params[:limit] || 20).to_i.clamp(1, 50)

    events_scope = visible_events
    events_scope = events_scope.where('id < ?', prev_id) if prev_id.present?
    events = events_scope.limit(limit)
    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )

    @events = EventSerializer.new(
      events, params: { current_user: }
    ).as_json.map(&:deep_symbolize_keys)

    response.set_header('X-Events-Prev-Id', @events.last&.dig(:id).to_s)
    response.set_header('X-Events-Has-More', (@events.length >= limit).to_s)

    render partial: 'events/list', layout: false
  end

  def contribution_calendar
    # Contribution calendar (global, across teams)
    year = params[:year].to_i
    year = Time.now.year if year < 2000 || year > Time.now.year
    now_time = year == Time.now.year ? Time.now : Time.new(year, 12, 31, 23, 59, 59)
    begin_time = now_time - 1.year

    result = {}
    d = begin_time.to_date
    while d <= now_time.to_date
      result[d.strftime('%d%m%Y')] = 0
      d += 1
    end

    @user.contributions
         .between_times_with_date_time(begin_time.beginning_of_day, now_time.end_of_day)
         .select('date_time, count')
         .each do |c|
      key = c.date_time&.strftime('%d%m%Y')
      result[key] = c.count if key && result.key?(key)
    end

    render json: { contributions: result }
  end

  def contribution_years
    # Contribution years list (global)
    years = @user.contributions
                 .where('count > 0')
                 .distinct
                 .pluck(Arel.sql('EXTRACT(YEAR FROM date_time)::int'))
                 .sort
                 .reverse
    years = [ Time.now.year ] if years.empty?
    years.unshift(Time.now.year) unless years.include?(Time.now.year)
    render json: { years: }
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

  def visible_repos
    # Return visible repos based on viewer permissions
    return @user.repos.where(visibility: :public) if current_user.blank?
    return @user.repos if @user == current_user

    # Public repos + repos where viewer has access
    @user.repos.where(visibility: :public)
         .or(@user.repos.joins(:repo_members).where(repo_members: { user_id: current_user.id }))
  end

  def visible_teams
    # Return visible teams based on viewer permissions
    return @user.teams.where(visibility: :public) if current_user.blank?
    return @user.teams if @user == current_user

    # Public teams + teams where viewer is also a member
    public_teams = @user.teams.where(visibility: :public)
    common_teams = @user.teams.joins(:team_members)
                        .where(team_members: { user_id: current_user.id, active: true })
    (public_teams + common_teams).uniq
  end

  def visible_events
    # Return visible events based on viewer permissions
    return Event.where(author_id: @user.id, visibility: :public) if current_user.blank?
    return Event.where(author_id: @user.id) if @user == current_user

    # Public events + events from teams viewer has access to
    Event.where(author_id: @user.id)
         .where('visibility = ? OR team_id IN (?)',
                :public,
                current_user.teams.pluck(:id))
  end

  def find_context_team
    # Extract team context from params
    team_path = params[:team_context]
    return nil if team_path.blank?

    Team.find_by(complete_path: team_path) || Team.find_by(path: team_path)
  end
end
