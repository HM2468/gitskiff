# frozen_string_literal: true

class TeamMembersController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_member!
  before_action :find_member

  def show
  end

  def events
    prev_id = params[:prev_id]
    limit   = (params[:limit] || 20).to_i.clamp(1, 50)

    events = Event.with_team(@team, prev_id, limit, scope: 'my', user_ids: [ @member_user.id ], show_all: true)
                  .where('events.target_type IS NULL OR events.target_type IN (?)', %w[Repo Note Ticket PullRequest User])
    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )

    @events = EventSerializer.new(
      events, params: { current_user: }
    ).as_json.map(&:deep_symbolize_keys)
    response.set_header('X-Events-Prev-Id',  @events.last&.dig(:id).to_s)
    response.set_header('X-Events-Has-More', (@events.length >= limit).to_s)
    render partial: 'events/list', layout: false
  end

  def contribution_years
    years = @member_user.contributions
                        .where('count > 0')
                        .distinct
                        .pluck(Arel.sql('EXTRACT(YEAR FROM date_time)::int'))
                        .sort
                        .reverse
    years = [ Time.now.year ] if years.empty?
    years.unshift(Time.now.year) unless years.include?(Time.now.year)
    render json: { years: }
  end

  def contribution_calendar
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

    @member_user.contributions
                .between_times_with_date_time(begin_time.beginning_of_day, now_time.end_of_day)
                .select('date_time, count')
                .each do |c|
      key = c.date_time&.strftime('%d%m%Y')
      result[key] = c.count if key && result.key?(key)
    end

    render json: { contributions: result }
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    return render_404 unless @team
  end

  def authorize_team_member!
    return if @team.member(current_user)&.active? || current_user&.super_admin?

    return render_403
  end

  def find_member
    @member_user = @team.all_users.find_by(username: params[:username])
    return render_404 unless @member_user

    @member = @team.member(@member_user)
    return render_404 unless @member
  end
end
