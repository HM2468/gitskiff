# frozen_string_literal: true

# Team home — four tabs of team data, switched by the mid bar and each a
# drill-down into filtered lists or a single record:
#   GET /:team/home                 activity stream
#   GET /:team/home/pull_requests   open pull requests
#   GET /:team/home/sprint_tickets  tickets of the active sprints, by phase
#   GET /:team/home/trends          trend charts
class TeamHomeController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'home' }
  # The selected mid-bar tab (shared/team_mid_bar_nav)
  before_action { @home_tab = action_name == 'index' ? 'activity' : action_name }
  # Mid-bar counts; the tabs are full-page links, so they render on every visit
  before_action :set_mid_bar_counts
  skip_before_action :set_mid_bar_counts, only: %i[legacy_code_activity change_sprint_ticket_phase]
  # The "Load more" batches render the feed partial only, no mid bar
  skip_before_action :set_mid_bar_counts, if: -> { params[:prev_id].present? }

  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError do
    render_403
  end

  # GET /:team/home — the first batch of the feed renders with the page;
  # "Load more" (events-feed) fetches the following batches with the prev_id
  # cursor and receives the events/list partial
  def index
    result = Activities::TeamFeedService.new(@team, current_user,
                                             kind: params[:kind], period: params[:period], prev_id: params[:prev_id],
                                             per_page: per_page_param(default: PAGE_SIZE_MD)).call
    @kind        = result.payload[:kind]
    @period      = result.payload[:period]
    @kind_counts = result.payload[:kind_counts]
    @events      = serialize_feed(result.payload[:events])
    @prev_id     = result.payload[:prev_id]
    @has_more    = result.payload[:has_more]

    return unless params[:prev_id].present?

    response.set_header('X-Events-Prev-Id', @prev_id.to_s)
    response.set_header('X-Events-Has-More', @has_more.to_s)
    # An empty batch has nothing to add to the feed
    return head :no_content if @events.empty?

    render partial: 'events/list', layout: false
  end

  # GET /:team/home/pull_requests
  def pull_requests
    result = Teams::OpenPullRequestsService.new(@team, current_user,
                                                params.permit(:chip, :repo_id, :author_id).to_h.symbolize_keys
                                                     .merge(page: page_param, per_page: per_page_param(default: PAGE_SIZE_LG))).call
    @pull_requests = result.payload[:pull_requests]
    @chip          = result.payload[:chip]
    @chip_counts   = result.payload[:chip_counts]
    @pr_filters    = result.payload[:filters]
    @repositories  = result.payload[:repositories]
    @authors       = result.payload[:authors]
  end

  # GET /:team/home/sprint_tickets
  def sprint_tickets
    result = Sprints::BoardService.new(@team, current_user,
                                       sprint_id: params[:sprint_id], filter: params[:filter], zone: viewer_time_zone).call
    return render_403 unless result.success?

    @sprints         = result.payload[:sprints]
    @sprint          = result.payload[:sprint]
    @planned_sprints = result.payload[:planned_sprints]
    @can_update      = result.payload[:can_update]
    @filter          = result.payload[:filter]
    @phase_counts    = result.payload[:phase_counts]
    @filter_counts   = result.payload[:filter_counts]
    @columns         = result.payload[:columns]
    @movable_ids     = result.payload[:movable_ids]
    @open_children_counts = result.payload[:open_children_counts]
  end

  def change_sprint_ticket_phase
    input = params.permit(:id, :sprint_id, :state_id, :phase, :confirmed, :confirmed_children)
    result = Tickets::ChangePhaseService.new(@team, current_user, input).call
    return render json: { error: result.message }, status: result.http_status unless result.success?

    ticket = result.payload.fetch(:ticket)
    sprint = @team.sprints.find(ticket.sprint_id)
    visible_tickets = TeamPolicy::Scope.new(current_user, @team).resolve_tickets.where(sprint_id: sprint.id)
    phase_counts = visible_tickets.joins(:ticket_state).group('ticket_states.phase').count
    children = visible_tickets.where(id: result.payload[:resolved_child_ids]).phase_resolved
                              .includes(:ticket_state, :assignee, :repo, ticket_type: :ticket_priorities)
    cards = [ticket, *children]
    team_path = @team.complete_path.presence || @team.path
    streams = cards.map do |card|
      movable = can?(current_user, :update_main, card)
      turbo_stream.replace("sprint_board_ticket_#{card.id}", partial: 'team_home/sprint_ticket',
        locals: { ticket: card, movable:, open_children: movable ? card.descendants.not_finished.count : 0, team_path: })
    end
    streams << turbo_stream.replace('sprint_board_progress', partial: 'team_home/sprint_board_progress',
                                     locals: { sprint:, phase_counts:, team_path: })
    TicketAttributes::STATE_PHASES.each do |phase|
      streams << turbo_stream.update("sprint_board_phase_count_#{phase}", phase_counts[phase].to_i.to_s)
    end
    # The reply is streams only, so the confirmation rides along as a `flash`
    # action (application.js) — set only when the phase really changed
    from_phase = result.payload[:from_phase]
    if from_phase
      streams << helpers.turbo_stream_action_tag(:flash, type: 'notice',
        message: t('teams.dashboard.sprint_tickets.phase_move.changed', ident: ticket.ident,
          from: helpers.ticket_phase_label(from_phase), to: helpers.ticket_phase_label(input[:phase])))
    end
    render turbo_stream: streams
  end

  # GET /:team/home/trends
  def trends
    @dashboard = Teams::DashboardService.new(current_user, @team, zone: viewer_time_zone).call
  end

  # Pages opened before polling was removed still request this frame.
  def legacy_code_activity
    unless request.headers['Turbo-Frame'] == 'team_code_activity'
      return redirect_to team_home_path(@team.complete_path.presence || @team.path)
    end

    activity = Teams::DashboardService.new(current_user, @team, zone: viewer_time_zone).code_activity
    render partial: 'team_home/legacy_code_activity', locals: { activity: }
  end

  private

  def set_mid_bar_counts
    dashboard = Teams::DashboardService.new(current_user, @team)
    @open_pr_count      = dashboard.open_pull_requests.count
    @sprint_ticket_count = dashboard.unfinished_sprint_tickets.count
  end

  # The events/list partial reads serialized hashes, dated in the viewer's zone
  def serialize_feed(events)
    events = Event.preload_data(events, [ :target, :team, :event_data_obj, :author, repo: :namespace ])
    EventSerializer.new(events, params: { current_user: }).as_json.map(&:deep_symbolize_keys).each do |event|
      event[:created_at] = event[:created_at].to_time.in_time_zone(viewer_time_zone).iso8601
    end
  end
end
