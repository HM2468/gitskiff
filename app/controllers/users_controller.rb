# frozen_string_literal: true

class UsersController < ApplicationController
  before_action :authenticate_user!
  before_action :find_user

  def show
  end

  def event_list
    prev_id  = params[:prev_id]
    limit    = (params[:limit] || 20).to_i.clamp(1, 50)
    show_all = @user == current_user

    events = Event.with_user(@user, prev_id, limit, show_all)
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

  def contribution_calendar
    year     = params[:year].to_i
    year     = Time.now.year if year < 2000 || year > Time.now.year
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

  private

  def find_user
    @user = User.find_by!(username: params[:namespace])
  rescue ActiveRecord::RecordNotFound
    render template: 'home/error_404', status: :not_found, layout: 'error'
  end
end
