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
  # to allow filtering tickets by an unassigned User or Milestone
  def unassigned_filter
    # Milestone uses :title, Ticket uses :name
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

  def tickets_active_milestones(project_id = nil)
    return Milestone.none if @repo.blank? && @group.blank?

    unless @team.is_a?(Team) && can?(current_user, :access, @team)
      data = if @group.present?
               return Milestone.none if @repos.blank?

               @group.milestones(@repos.ids)
             else
               @repo.milestones.active.recent
             end
      return data
    end

    if @repo.present?
      return @repo.milestones.active
    end

    if project_id.blank?
      @team.milestones_by_user(current_user)
    elsif project_id.to_i.zero?
      @team.milestones_by_user(current_user).where(project_id: 0)
    else
      project = @team.projects.find_by_id(project_id)
      return Milestone.none unless current_user.can?(:read_project, project)

      project.milestones.active
    end
  end

  def get_ticket_types
    return TicketType.default_types.order(:serial) if @repo&.team_id.to_i.zero? || @team.blank?

    project_ids = (params[:project_id]&.split(',').presence || @repo.projects.pluck(:id)) - [ 0 ]
    return get_project_ticket_types(@team.id, project_ids) if project_ids.present?

    get_team_ticket_types(@team.id)
  end

  def get_project_ticket_types(team_id, project_ids)
    return TicketType.default_types if team_id.to_i.zero?

    settings = TicketTypeProjectSetting.where(team_id:, project_id: project_ids)

    return get_team_ticket_types(team_id) unless settings.exists?

    ticket_types = TicketType.joins(:ticket_type_project_settings).where(
      ticket_type_project_settings: {
        team_id:,
        project_id: project_ids,
        state: TicketTypeProjectSetting::OPEN_INT
      },
      ticket_types: { team_id: }
    ).distinct.order('ticket_type_project_settings.sort')

    ticket_types.present? ? ticket_types : get_team_ticket_types(team_id).where(is_system: true)
  end

  def get_team_ticket_types(team_id)
    TicketType.where(state: TicketType::OPEN_INT, team_id:).order(:serial)
  end

  def tickets_active_projects
    return Project.none if @repo.blank? && @group.blank?

    if @team.present? && can?(current_user, :access, @team)
      @team.projects_by_user(current_user).order('id desc').to_a
    elsif @group.present?
      Project.joins(:repos).where(repos: { namespace_id: @group.id }).order(id: :desc).to_a
    else
      projects = @repo.projects_with_cache.sort { |a, b| b.id <=> a.id }
      if @team.present? && !@team.find_member_in_cached(user_id: current_user&.id)
        no_auth_project_ids = @team.projects.joins(:repos).where(repos: { id: @repo.id }).ids
        projects.delete_if { |project| project.id.in?(no_auth_project_ids) }
      else
        projects
      end
    end
  end

  def tickets_repo_member
    @repo.users_repos.includes(:user).select('user_id')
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
      milestone_id: params[:milestone_id],
      ticket_search: params[:ticket_search],
      sort: params[:sort],
      branch: params[:branch],
      state: params[:state],
      project_id: params[:project_id],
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

  def tickets_cache_key
    label = Label.find_by_name(params[:label_name]) if params[:label_name]
    sparams = [
        params[:status].blank? ? tickets_filter[:open] : params[:status],
        label.try(:cache_key),
        params[:milestone_id],
        params[:assignee_id],
        params[:ticket_search],
        params[:page],
        params[:sort]
    ]
    scope = params[:scope].blank? ? tickets_scope[:all] : params[:scope]
    # auto invalidate when ticket add/update/delete
    skey = "#{@repo.tickets.maximum(:updated_at).try(:to_i)}-#{@repo.tickets.count}"
    skey << "-labels-#{@repo.labels.maximum(:updated_at).try(:to_i)}"

    if current_user
      if scope == tickets_scope[:all]
        [ @repo, "tickets-#{skey}-filters-#{sparams.join(':')}-#{scope}" ]
      else
        [ @repo, "tickets-#{skey}-filters-#{sparams.join(':')}-#{scope}-#{current_user.id}" ]
      end
    else
      [ @repo, "tickets-#{skey}-filters-#{sparams.join(':')}" ]
    end
  end

  def label_color(color)
    return 'white' unless color.present?
    red   = (color[0] + color[1]).to_i(16)
    green = (color[2]+color[3]).to_i(16)
    blue  = (color[4] + color[5]).to_i(16)
    light = red * 0.3 + green * 0.6 + blue * 0.1
    if light > 125.5
      'black'
    else
      'white'
    end
  end

  def user_create_count(user)
    tmp_params = params.dup
    tmp_params[:author_id] = user.id
    tmp_params[:count] = 'count'
    ::Tickets::ListService.new(current_user, tmp_params).repo_tickets(@repo).count
  end

  def all_count
    tmp_params = params.dup
    tmp_params[:scope] = tickets_scope[:all]
    tmp_params[:count] = 'count'
    ::Tickets::ListService.new(current_user, tmp_params).repo_tickets(@repo).count
  end

  def to_me_count
    tmp_params = params.dup
    tmp_params[:scope] = tickets_scope[:to_me]
    tmp_params[:count] = 'count'
    ::Tickets::ListService.new(current_user, tmp_params).repo_tickets(@repo).count
  end

  def by_me_count
    tmp_params = params.dup
    tmp_params[:scope] = tickets_scope[:by_me]
    tmp_params[:count] = 'count'
    ::Tickets::ListService.new(current_user, tmp_params).repo_tickets(@repo).count
  end

  def the_count
    case params[:state]
    when Ticket::ALL_STATE
        total_count
    when Ticket::CLOSED_STATE
        closed_count
    when Ticket::PROGRESSING_STATE
        progressing_count
    when Ticket::REJECTED_STATE
        rejected_count
    else
        open_count
    end
  end

  def rejected_count
    fetch_ticket_count([ '@rejected_count@' ], { state: Ticket::REJECTED_STATE })
  end

  def total_count
    fetch_ticket_count([ '@total_count@' ], { state: Ticket::ALL_STATE })
  end

  def open_count
    fetch_ticket_count([ '@open_count@' ], { state: Ticket::OPEN_STATE })
  end

  def closed_count
    fetch_ticket_count([ '@closed_count@' ], { state: Ticket::CLOSED_STATE })
  end

  def progressing_count
    fetch_ticket_count([ '@progresssing_count@' ], { state: Ticket::PROGRESSING_STATE })
  end

  def not_finished_count
    open_count.to_i + progressing_count.to_i
  end

  def link_to_title
  end

  def ticket_top_level
    {
      'Not pinned'    => Ticket::Top_Level_Null,
      'Priority: High'    => Ticket::Top_Level_High,
      'Priority: Medium'  => Ticket::Top_Level_Medium,
      'Priority: Low'     => Ticket::Top_Level_Low
    }
  end

  def ticket_priority(from_team: nil)
    if from_team.present?
      from_team.get_priority_template.invert
    else
      {
        'Priority: Unspecified ' => Ticket::Priority_Null,
        'Priority: Trivial' => Ticket::Priority_Trivial,
        'Priority: Minor' => Ticket::Priority_Minor,
        'Priority: Major' => Ticket::Priority_Major,
        'Priority: Critical' => Ticket::Priority_Critical
      }
    end
  end

  def priority_text(priority, local = I18n.locale.to_s, from_team: nil)
    if from_team.present?
      priority_template = from_team.get_priority_template
      priority_template[priority]
    else
      case priority
      when Ticket::Priority_Null
        'Unspecified'
      when Ticket::Priority_Trivial
        'Trivial'
      when Ticket::Priority_Minor
        'Minor'
      when Ticket::Priority_Major
        'Major'
      when Ticket::Priority_Critical
        'Critical'
      end
    end
  end

  def top_level_text(top_level, local = I18n.locale.to_s)
    case top_level
    when Ticket::Top_Level_Null
      'Not pinned'
    when Ticket::Top_Level_Low
      'Low'
    when Ticket::Top_Level_Medium
      'Medium'
    when Ticket::Top_Level_High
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
      ProUrl.ticket(ticket)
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

  def cared_tickets_count(state = Ticket::OPEN_STATE)
    Ticket.not_internal_repo.cared(current_user).count
  end

  def illegal_link_tickets(ticket, type = nil)
    illegal_tickets = []
    return illegal_tickets if ticket.blank?
    return illegal_tickets unless [ :schedule, :state ].include?(type&.to_sym)

    ticket.dependence_link_refs.where(ref_type: TicketDependence::DEPENDENCE_TYPE).includes(:pre_ticket, :latter_ticket).each do |dependence|
      target_ticket, direction = dependence.pre_ticket_id == ticket.id ? [ dependence.latter_ticket, TicketDependence::LATTER ] : [ dependence.pre_ticket, TicketDependence::PRE ]
      pre_ticket, latter_ticket = dependence.pre_ticket_id == ticket.id ? [ ticket, dependence.latter_ticket ] : [ dependence.pre_ticket, ticket ]

      next if ticket.send("link_ticket_#{type}_check?".to_sym, target_ticket, dependence.ref_type, direction)

      ticket_message = 'Ticket'

      if pre_ticket.id == ticket.id
        pre_ticket_message = 'This Ticket'
        latter_ticket_message = "#{ticket_message}#{latter_ticket.title_to_link}"
      elsif latter_ticket.id == ticket.id
        pre_ticket_message = "#{ticket_message}#{pre_ticket.title_to_link}"
        latter_ticket_message = 'This Ticket'
      else
        latter_ticket_message = "#{ticket_message}#{latter_ticket.title_to_link}"
        pre_ticket_message = "#{ticket_message}#{pre_ticket.title_to_link}"
      end

      ticket_data = {
        number: target_ticket.ident,
        ref_type: dependence.ref_type_name,
        ref_type_describe: TicketDependence::ATTRIBUTE_NAMES[dependence.ref_type.to_s] || dependence.ref_type.to_s,
        message: ({
          'schedule' => {
            'finish_to_finish' => 'The end date of %{pre_ticket} needs to be earlier than the end date of %{latter_ticket}.',
            'start_to_finish'  => 'The start date of %{pre_ticket} needs to be earlier than the end date of %{latter_ticket}.',
            'finish_to_start'  => 'The end date of %{pre_ticket} needs to be earlier than the start date of %{latter_ticket}',
            'start_to_start'   => 'The start date of %{pre_ticket} needs to be earlier than the start date of %{latter_ticket}'
          },
          'state' => {
            'finish_to_finish' => 'After %{pre_ticket} is completed, %{latter_ticket} can be completed.',
            'start_to_finish'  => 'After %{pre_ticket} starts, %{latter_ticket} can be completed.',
            'finish_to_start'  => '%{pre_ticket} must be completed before %{latter_ticket} can start',
            'start_to_start'   => 'After %{pre_ticket} starts, %{latter_ticket} can start'
          }
        }.dig(type.to_s, dependence.ref_type.to_s) || '').then { |tmpl| tmpl % { pre_ticket: pre_ticket_message, latter_ticket: latter_ticket_message } }
      }
      illegal_tickets.push(ticket_data)
    end
    illegal_tickets
  end

  def tickets_quick_filter_title
    return 'All' if current_user.blank?
    if params[:collaborator_ids].to_i == current_user.id
      'Collaborated on'
    elsif params[:assignee_id].to_i == current_user.id
      'My Assignments'
    elsif params[:author_id].to_i == current_user.id
      'Created by Me'
    elsif params[:scope] == 'my-tickets'
      'Related to Me'
    else
      'All'
    end
  end

  def project_filter_title
    case params[:project_id]
    when nil
      'Repo'
    when '0'
      'Unrepoed tickets'
    when 'all'
      'Associated repos'
    else
      project = @team.projects.find_by(id: params[:project_id])
      project.present? ? project.name : 'Repo'
    end
  end

  def can_operated_more
    return false if current_user.blank?
    if can?(current_user, :setting, @repo)
      true
    else
      @repo.in_team? ? can?(current_user, :global_read_label_manage, @repo.team) : can?(current_user, :modify_ticket, @repo)
    end
  end

  def security_hole_operator(ticket, repo)
    if ticket.security_hole?
      op_user = ticket.operate_logs.find_by(state_type: TicketOperateLog::STATE_TYPE[:change_security_hole])&.user
      op_user = op_user.present? ? op_user : ticket.updated_by
      return op_user&.nickname(current_user, repo&.team)
    end
    ''
  end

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
    key = "#{key.join(':')}:count_key:#{tmp_params[:milestone_id]}:#{tmp_params[:label_name]}:#{tmp_params[:author_id]}:#{tmp_params[:ticket_state_id]}:#{params[:assignee_id]}:#{tmp_params[:state]}:#{tmp_params[:project_id]}:#{Ticket.user_classification_for_security(user, @repo)}"
    count = Rails.cache.hget(hash_key, key)
    return count if count.present?

    tmp_params[:project_id] = tickets_active_projects.map(&:id) if params[:project_id] == 'all'
    count = ::Tickets::ListService.new(user, tmp_params).repo_tickets(@repo).count
    Rails.cache.hset(hash_key, key, count)
    Rails.cache.expireat(hash_key, (Time.now + CACHE_VALID_TIME.day).to_i)
    count
  end

  def fetch_ticket_count_by_group(tmp_params, key, count_params, user)
    hash_key = "#{Ticket::COUNT_GROUP_HASH_KEY}#{@group.id}"
    key_str  = tmp_params.slice(
                                :milestone_id, :label_name, :author_id,
                                :ticket_state_id, :assignee_id, :state,
                                :project_id
                               ).values.join(':')
    key = "#{key.join(':')}:count_key:" + key_str
    count = Rails.cache.hget(hash_key, key)
    return count if count.present?

    tmp_params[:project_id] = tickets_active_projects.map(&:id) if params[:project_id] == 'all'
    count = ::Projects::Tickets::ListService.new(user, tmp_params).community_group_tickets(@group).count
    Rails.cache.hset(hash_key, key, count)
    Rails.cache.expireat(hash_key, (Time.now + CACHE_VALID_TIME.day).to_i)
    count
  end

  def url_to_ticket_or_task(ticket)
    if ticket.in_repo?
      repo_ticket_path(ticket.repo, ticket)
    else
      ProUrl.ticket(ticket)
    end
  end

  def task_or_ticket_path(ticket)
    return if ticket.blank?

    enterpise = ticket.team
    project = ticket.project
    if can_link_team?(current_user, ticket)
      project.present? ? ProUrl.project_ticket(ticket, team: enterpise, project:) : ProUrl.ticket(ticket, team:)
    elsif ticket.repo
      repo_ticket_path(ticket.repo, ticket)
    end
  end

  def task_or_ticket_url(ticket = nil, user = nil)
    return if ticket.blank?
    user ||= current_user if defined?(current_user)
    if user && team_member?(ticket.team, user)
      ProUrl.ticket(ticket)
    elsif ticket.repo
      repo_ticket_url(ticket.repo, ticket)
    end
  end

  def ticket_priority_hash
    {
      Ticket::Priority_Null => { color: '#B0B0B0', text: t('repo.tickets.tickets_detail.priority_null') },
      Ticket::Priority_Critical => { color: '#EF0016', text: t('repo.tickets.tickets_detail.priority_critical') },
      Ticket::Priority_Major => { color: '#FF8F00', text: t('repo.tickets.tickets_detail.priority_major') },
      Ticket::Priority_Minor => { color: '#008AFF', text: t('repo.tickets.tickets_detail.priority_minor') },
      Ticket::Priority_Trivial => { color: '#73E06F', text: t('repo.tickets.tickets_detail.priority_trivial') }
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

  def ticket_dependence_types
    TicketDependence.ref_type_abbreviation.map do |key, value|
      {}.tap do |i|
        i[:label] = "#{value}: " + (TicketDependence::ATTRIBUTE_NAMES[key.to_s] || key.to_s)
        i[:value] = key
      end
    end
  end

  def ticket_dependence_directions
    directions = TicketDependence.directions.map do |direction|
      {}.tap do |i|
        i[:value] = direction
        i[:label] = TicketDependence::ATTRIBUTE_NAMES[direction] || direction
      end
    end
    directions.push({ value: 'none', label: 'None' })
  end
end
