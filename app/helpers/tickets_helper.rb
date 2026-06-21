module TicketsHelper
  ZERO             = 0
  CACHE_VALID_TIME = 3
  include PullRequestsHelper

  def ticket_base_data(ticket)
    return {} if ticket.blank?
    {
      id: ticket.id,
      iid: ticket.iid,
      ident: ticket.ident,
      title: html_escape(ticket.display_title),
      path: repo_ticket_path(ticket.repo, ticket)
    }
  end

  def ticket_related_pr_data(ticket, pr_id)
    return {} if ticket.blank?
    ticket_base_data(ticket).merge({
      is_related: pr_id.zero? ? false : ticket.related_pr_tasks.any? { |task| task.assignmentable_id == pr_id }
    })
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

    if @repo.used_default_tickets_tracker?
      repo_tickets_filter_path(@repo)
    else
      url = Gitskiff.config.gitskiff.tickets_tracker[@repo.tickets_tracker]['repo_url']
      url.gsub(':repo_id', @repo.id.to_s)
          .gsub(':tickets_tracker_id', @repo.tickets_tracker_id.to_s)
    end
  end

  def url_for_new_ticket
    return '' if @repo.nil?

    if @repo.used_default_tickets_tracker?
      url = new_repo_ticket_path repo_id: @repo
    else
      url = Gitskiff.config.gitskiff.tickets_tracker[@repo.tickets_tracker]['new_ticket_url']
      url.gsub(':repo_id', @repo.id.to_s)
          .gsub(':tickets_tracker_id', @repo.tickets_tracker_id.to_s)
    end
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


  def ticket_top_level
    {
      'Not pinned'    => Ticket::TOP_LEVEL_NONE,
      'Priority: High'    => Ticket::TOP_LEVEL_HIGH,
      'Priority: Medium'  => Ticket::TOP_LEVEL_MEDIUM,
      'Priority: Low'     => Ticket::TOP_LEVEL_LOW
    }
  end

  def ticket_priority(from_team: nil)
    if from_team.present?
      from_team.get_priority_template.invert
    else
      {
        'Priority: Unspecified ' => Ticket::PRIORITY_NONE,
        'Priority: Trivial' => Ticket::PRIORITY_LOW,
        'Priority: Minor' => Ticket::PRIORITY_MEDIUM,
        'Priority: Major' => Ticket::PRIORITY_HIGH,
        'Priority: Critical' => Ticket::PRIORITY_CRITICAL
      }
    end
  end

  def priority_text(priority, local = I18n.locale.to_s, from_team: nil)
    if from_team.present?
      priority_template = from_team.get_priority_template
      priority_template[priority]
    else
      case priority
      when Ticket::PRIORITY_NONE
        'Unspecified'
      when Ticket::PRIORITY_LOW
        'Trivial'
      when Ticket::PRIORITY_MEDIUM
        'Minor'
      when Ticket::PRIORITY_HIGH
        'Major'
      when Ticket::PRIORITY_CRITICAL
        'Critical'
      end
    end
  end

  def top_level_text(top_level, local = I18n.locale.to_s)
    case top_level
    when Ticket::TOP_LEVEL_NONE
      'Not pinned'
    when Ticket::TOP_LEVEL_LOW
      'Low'
    when Ticket::TOP_LEVEL_MEDIUM
      'Medium'
    when Ticket::TOP_LEVEL_HIGH
      'High'
    end
  end

  def ticket_top_style(level)
    case level
    when 1
        'green'
    when 2
        'orange'
    when 3
        'red'
    else
        'gray'
    end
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
    path = "https://#{Settings.gitskiff[:host]}#{args[1]}"
    name = args[0]
    target = args[2].blank? ? '' : args[2][:target]
    target.blank? ? "<a href='#{ path }'>#{ name }</a>" : "<a href='#{ path }' target='#{ target }'>#{name}</a>"
  end

  def ticket_path(ticket)
    if ticket.in_team?
      # Required for Banzai::Filter::ReferenceFilter

    else
      # Required for Banzai::Filter::ReferenceFilter
      Gitskiff::Routes.url_helpers.repo_ticket_path(ticket.repo, ticket)
    end
  end

  def state_count(state)
    fetch_ticket_count([ '@ticket_state_count@' ], { state: })
  end

  # Required for Banzai::Filter::ReferenceFilter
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
    key = "#{key.join(':')}:count_key:#{tmp_params[:label_name]}:#{tmp_params[:author_id]}:#{tmp_params[:state_id]}:#{params[:assignee_id]}:#{tmp_params[:state]}:#{Ticket.user_classification_for_security(user, @repo)}"
    count = Rails.cache.hget(hash_key, key)
    return count if count.present?

    count = ::Tickets::ListService.new(user, tmp_params).repo_tickets(@repo).count
    Rails.cache.hset(hash_key, key, count)
    Rails.cache.expireat(hash_key, (Time.now + CACHE_VALID_TIME.day).to_i)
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
    Rails.cache.expireat(hash_key, (Time.now + CACHE_VALID_TIME.day).to_i)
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

  def ticket_priority_hash
    {
      Ticket::PRIORITY_NONE => { color: '#B0B0B0', text: t('repo.tickets.tickets_detail.priority_null') },
      Ticket::PRIORITY_CRITICAL => { color: '#EF0016', text: t('repo.tickets.tickets_detail.priority_critical') },
      Ticket::PRIORITY_HIGH => { color: '#FF8F00', text: t('repo.tickets.tickets_detail.priority_major') },
      Ticket::PRIORITY_MEDIUM => { color: '#008AFF', text: t('repo.tickets.tickets_detail.priority_minor') },
      Ticket::PRIORITY_LOW => { color: '#73E06F', text: t('repo.tickets.tickets_detail.priority_trivial') }
    }
  end

  def state_to_text(state)
    case state
    when Ticket::OPEN_STATE
        'Open'
    when Ticket::CLOSED_STATE
        'Done'
    when Ticket::REJECTED_STATE
        'Closed'
    when Ticket::PROGRESSING_STATE
        'Ongoing'
    else
        'All'
    end
  end

  def ticket_types_data(ticket_types, repo_template = nil)
    ticket_types.order(:serial).includes(:ticket_states).map do |ticket_type|
      {
        id: ticket_type.id,
        name: ticket_type.title,
        template: ticket_type.template.present? ? ticket_type.template : repo_template,
        states: ticket_type.ticket_type_state_refs.sort_by(&:serial).map do |ref|
          ticket_state_data(ref.ticket_state).merge!(category: ref.category)
        end
      }
    end
  end

  def ticket_state_data(ticket_state)
    {
      id: ticket_state.id,
      name: ticket_state.to_text,
      icon: ticket_state.icon,
      color: ticket_state.color,
      command: ticket_state.command
    }
  end

end
