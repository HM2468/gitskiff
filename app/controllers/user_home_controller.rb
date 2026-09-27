# frozen_string_literal: true

class UserHomeController < ApplicationController
  include UserHomeNamespace

  before_action { @sidebar_tab = action_name }

  def teams
    @sub = params[:sub].presence || 'all'
    @teams = case @sub
             when 'owner'  then current_user.teams.where(owner_id: current_user.id)
             when 'member' then current_user.teams.where.not(owner_id: current_user.id)
             else               current_user.teams
             end
    @teams = @teams.reorder(updated_at: :desc).page(page_param).per(per_page_param)
  end

  def repos
    service = Repos::ListService.new(current_user, nil, params)
    @repos = service.call
    @push_sparklines = AccessLog.push_sparklines(@repos.map(&:id))
    @repo_overview = Repos::OverviewService.new(service.base_scope).call
  end

  def pull_requests
    @sub = params[:sub].presence || 'open'
    pr_base = current_user.cared_pull_requests.not_internal_repo
    service = Gitskiff::FilterService.new(pr_base, { scope: 'all' }, 'pull_request')
    service.need_count = true
    @pull_requests = service.call.distinct.page(page_param).per(per_page_param)
    @open_count   = service.open_count.to_i
    @merged_count = service.merged_count.to_i
    @closed_count = service.close_count.to_i
  end

  def tickets
    @sub = params[:sub].presence || 'open'
    scope_map = { 'assigned' => 'assigned-to-me', 'created' => 'created-by-me' }
    ticket_scope = scope_map[@sub] || 'cared-by-me'
    state = @sub == 'closed' ? 'closed' : 'open'

    base = ::Tickets::ListService.new(current_user, { scope: ticket_scope, state: })
                                 .exclude_private_repos
    state_counts = base.unscope(where: :state_id)
                       .unscope(:offset, :order)
                       .joins(:ticket_state)
                       .group('ticket_states.phase')
                       .count
    @tickets      = base.includes(:author, :ticket_state, :assignee, :ticket_type).page(page_param).per(per_page_param)
    @open_count   = state_counts['open'].to_i
    @closed_count = state_counts['closed'].to_i
  end

  def settings
    redirect_to profile_account_path(namespace: current_user.username)
  end

  # API v2 docs: an overview tab (auth, errors, pagination) plus one
  # Swagger UI tab per OpenAPI tag
  def api_docs
    doc = OpenapiDocument.fetch('v2')
    @api_tags = doc['tags'].map { |tag| tag['name'] }
    @api_tag = @api_tags.find { |name| name.parameterize == params[:tag] }
    @api_spec = api_spec_for_tag(doc, @api_tag) if @api_tag
  end

  private

  # Keeps only the operations of one tag; components stay whole so every $ref resolves
  def api_spec_for_tag(doc, tag)
    paths = doc['paths'].filter_map do |path, item|
      ops = item.select { |_, op| op.is_a?(Hash) && op['tags']&.include?(tag) }
      [ path, item.slice('parameters').merge(ops) ] if ops.any?
    end
    doc.merge('paths' => paths.to_h,
              'tags' => doc['tags'].select { |t| t['name'] == tag },
              'servers' => [ { 'url' => "#{request.base_url}/api/v2" } ])
  end
end
