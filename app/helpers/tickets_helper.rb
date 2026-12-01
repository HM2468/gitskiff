module TicketsHelper
  ZERO             = 0
  CACHE_VALID_TIME = 3
  include PullRequestsHelper

  def ticket_base_data(ticket)
    return {} if ticket.blank?
    {
      id: ticket.id,
      ident_iid: ticket.ident_iid,
      ident: ticket.ident,
      title: html_escape(ticket.display_title),
      path: repo_ticket_path(ticket.repo, ticket)
    }
  end

  # Pull requests linked to a ticket (ticket_links, PR side) that the user
  # may read, newest first, and how many linked ones stay hidden from them.
  # Used by the ticket page (team tickets and repo issues alike).
  def linked_pull_requests_for(ticket, user)
    pull_requests = ticket.linked_pull_requests.order(id: :desc).includes(repo: :namespace)
    readable = pull_requests.select { |pull_request| can?(user, :read, pull_request) }
    [ readable, pull_requests.size - readable.size ]
  end

  def repo_tickets_filter_path(repo, params = {})
    params[:f] ||= cookies['ticket_filter']
    repo_tickets_path repo, params
  end

  # Returns an OpenStruct object suitable for use by <tt>options_from_collection_for_select</tt>
  # to allow filtering tickets by an unassigned User
  def unassigned_filter
    # Filter by :name for tickets
    OpenStruct.new(id: 0, title: 'Unspecified', name: 'No Assignee')
  end

  def active_filter(status)
    'active' if params[:status] == tickets_filter[status]
  end

  def tickets_filter
    {
      all: 'all',
      open: 'open',
      closed: 'closed',
      started: 'started',
      approved: 'approved',
      merged: 'merged'
    }
  end

  def tickets_scope
    {
      all: 'all',
      to_me: 'assigned-to-me',
      by_me: 'created-by-me',
      collaborators: 'collaborators-by-me'
    }
  end

  def get_ticket_types
    return TicketType.default_types.order(:serial) if @repo&.team_id.to_i.zero? || @team.blank?

    get_team_ticket_types(@team.id)
  end

  def get_team_ticket_types(team_id)
    TicketType.where(state: TicketType::OPEN_INT, team_id:).order(:serial)
  end

  def tickets_repo_member
    @repo.can_assignee_users
  end

  def url_for_repo_tickets
    return '' if @repo.nil?

    repo_tickets_filter_path(@repo)
  end

  def url_for_new_ticket
    return '' if @repo.nil?

    new_repo_ticket_path repo_id: @repo
  end

  def ticket_sorts_text
    {
      default: t('repo.tickets.detail.title.sort'),
      default_sort: 'Default sort',
      last_updated: 'Updated earlier',
      recently_updated: 'Updated recently',
      oldest: 'Created earlier',
      newest: 'Created recently',
      high_priority: 'High priority',
      low_priority: 'Low priority'
    }
  end

  def ticket_query_builder(options = {})
    exits_opts = {
      label_ids: params[:label_ids],
      label_text: params[:label_text],
      ticket_search: params[:ticket_search],
      sort: params[:sort],
      branch: params[:branch],
      state: params[:state],
      priority: params[:priority],
      private_ticket: params[:private_ticket],
      repo_type: params[:repo_type],
      target_repo: params[:target_repo],
      repo_id: params[:repo_id],
      single_label_text: params[:single_label_text],
      single_label_id: params[:single_label_id]
    }

    if options[:skip_user].blank?
      exits_opts[:scope] = params[:scope]
      exits_opts[:assignee_id] = params[:assignee_id]
      exits_opts[:author_id] = params[:author_id]
      exits_opts[:collaborator_ids] = params[:collaborator_ids]
    end

    exits_opts.merge(options)
  end

  def tickets_filter_path(options = {})
    options = ticket_query_builder(options)

    path = request.path
    path << "?#{options.to_param}"
    path
  end


  def created_at_and_obj_to_hash(obj_array)
    hash = Hash.new
    obj_array.each do |obj|
      hash[obj.created_at] = obj
    end
    hash
  end

  def link_to_url(*args, &block)
    if respond_to?(:view_context)
      view_context.link_to(*args, &block)
    else
      link_to(*args, &block)
    end
  end

  def member_path(*args)
    path = "#{Settings.gitskiff[:url]}#{args[1]}"
    name = args[0]
    target = args[2].blank? ? '' : args[2][:target]
    target.blank? ? "<a href='#{ path }'>#{ name }</a>" : "<a href='#{ path }' target='#{ target }'>#{name}</a>"
  end

  # The repo issue page when the ticket is bound to a repo, else the team
  # ticket page (same rule as TicketRoutesHelper#ticket_page_path)
  def ticket_path(ticket)
    routes = Gitskiff::Routes.url_helpers
    if ticket.in_repo? && ticket.repo
      routes.repo_issue_path(ticket.repo.namespace.path, ticket.repo.path, ticket.id)
    else
      routes.team_ticket_show_path(ticket.team.complete_path.presence || ticket.team.path, ticket.id)
    end
  end

  def state_count(state)
    fetch_ticket_count([ '@ticket_state_count@' ], { state: })
  end

  # Also called as TicketsHelper.ticket_path by Markdown::References
  module_function :ticket_path


  private

  def fetch_ticket_count(key, count_params, user = current_user)
    has_params = current_controller?(:tickets)
    tmp_params = has_params ? params.dup : {}
    tmp_params.merge! count_params

    if @group.present?
      fetch_ticket_count_by_group(tmp_params, key, count_params, user)
    else
      fetch_ticket_count_by_repo(tmp_params, key, count_params, user)
    end
  end

  def fetch_ticket_count_by_repo(tmp_params, key, count_params, user)
    params = controller&.params || {}
    hash_key = "#{Ticket::COUNT_HASH_KEY}#{@repo.id}"
    key = "#{key.join(':')}:count_key:#{tmp_params[:label_name]}:#{tmp_params[:author_id]}:#{tmp_params[:state_id]}:#{params[:assignee_id]}:#{tmp_params[:state]}"
    count = Rails.cache.hget(hash_key, key)
    return count if count.present?

    count = ::Tickets::ListService.new(user, tmp_params).repo_issues(@repo).count
    Rails.cache.hset(hash_key, key, count)
    Rails.cache.expireat(hash_key, (Time.current + CACHE_VALID_TIME.day).to_i)
    count
  end

  def fetch_ticket_count_by_group(tmp_params, key, count_params, user)
    hash_key = "#{Ticket::COUNT_GROUP_HASH_KEY}#{@group.id}"
    key_str  = tmp_params.slice(
                                :label_name, :author_id,
                                :state_id, :assignee_id, :state
                               ).values.join(':')
    key = "#{key.join(':')}:count_key:" + key_str
    count = Rails.cache.hget(hash_key, key)
    return count if count.present?

    Rails.cache.hset(hash_key, key, count)
    Rails.cache.expireat(hash_key, (Time.current + CACHE_VALID_TIME.day).to_i)
    count
  end

  def url_to_ticket_or_task(ticket)
    if ticket.in_repo?
      repo_ticket_path(ticket.repo, ticket)
    else
    end
  end

  def task_or_ticket_path(ticket)
    return if ticket.blank?

    enterpise = ticket.team
  end

  def task_or_ticket_url(ticket = nil, user = nil)
    return if ticket.blank?
    user ||= current_user if defined?(current_user)
    if user && team_member?(ticket.team, user)
    elsif ticket.repo
      repo_ticket_url(ticket.repo, ticket)
    end
  end

  def ticket_state_data(ticket_state)
    {
      id: ticket_state.id,
      name: ticket_state.to_text,
      icon: ticket_state.icon,
      color: ticket_state.color,
      phase: ticket_state.phase
    }
  end
end
