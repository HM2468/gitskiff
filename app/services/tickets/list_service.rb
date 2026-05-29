module Tickets
  class ListService
    include PunditCan
    attr_reader :current_user, :params

    class ListServiceError < StandardError; end

    def initialize(user, params = {})
      @current_user = user
      @params = params
    end

    def team_tickets(team)
      if %w[joined-by-me my-tickets].include?(params[:scope].to_s)
        tickets = TeamPolicy::Scope.new(current_user, team).resolve_my_tickets
      else
        tickets = TeamPolicy::Scope.new(current_user, team).resolve_tickets
      end
      filter(tickets, team)
    end

    def team_repos_tickets(repo_ids, team)
      if %w[joined-by-me my-tickets].include?(params[:scope].to_s)
        tickets = TeamPolicy::Scope.new(current_user, team).resolve_my_tickets
      else
        tickets = TeamPolicy::Scope.new(current_user, team).resolve_tickets
      end
      tickets = tickets.where(repo_id: repo_ids)
      filter(tickets, team)
    end

    def team_dashboard_tickets(team)
      tickets = TeamPolicy::Scope.new(current_user, team).resolve_my_tickets
      case params[:scope_type]
      when 'todo'
        tickets = tickets.not_finished
      when 'today'
        tickets = tickets.where('"tickets".deadline >= ? and "tickets".deadline <= ?', Time.now.beginning_of_day, Time.now.end_of_day)
      when 'week'
        tickets = tickets.where('"tickets".deadline >= ? and "tickets".deadline <= ?', Time.now.beginning_of_week, Time.now.end_of_week)
      when 'overdue'
        tickets = tickets.where('"tickets".deadline < ?', Time.now)
      end

      filter(tickets, team)
    end

    def repo_tickets(repo, destination = 'community')
      team = repo.team
      if !repo.visibility_public? && team.present? && current_user.present? && can?(current_user, :access, team)
        tickets = TeamPolicy::Scope.new(current_user, team).resolve_repo_tickets(repo)
        filter(tickets, repo, destination)
      elsif can?(current_user, :read_ticket, repo)
        tickets = filter_by_security_hole(repo.tickets, repo)
        filter(tickets, repo, destination)
      else
        ::Ticket.none
      end
    end

    def pull_request_tickets(pull_request)
      filter_by_security_hole(pull_request.related_tickets, pull_request.repo)
    end

    def group_tickets(group, destination = 'community')
      ::Ticket.none
    end

    def ticket_link_tickets(ticket)
      team = ticket.team
      link_tickets = if team.present?
        TeamPolicy::Scope.new(current_user, team).resolve_link_tickets(ticket, params[:direction])
                     elsif can?(current_user, :read_ticket, ticket.repo)
        if params[:direction].present?
          if direction == 'pre'
            ticket.pre_tickets
          elsif direction == 'latter'
            ticket.latter_tickets.where('"ticket_dependences".ref_type != :q', q: 'normal')
          elsif direction == 'none'
            ticket.latter_tickets.where('"ticket_dependences".ref_type = :q', q: 'normal')
          end
        else
          ticket.link_tickets
        end
                     else
        return ::Ticket.none
                     end
      link_tickets = sort_for_team(link_tickets)

      refs_map = ticket.dependence_link_refs.index_by(&:target_id)

      link_tickets.each do |ticket|
        ref = refs_map[ticket.id] || {}
        ticket.ticket_dependence = ref
        ticket.ref_type = ref[:ref_type]
        ticket.direction = ref.direction(ticket) if ref.present?
      end
    end

    def ticket_link_tickets_count(ticket)
      team = ticket.team
      if team.present?
        link_tickets = TeamPolicy::Scope.new(current_user, team).resolve_link_tickets(ticket)
      elsif can?(current_user, :read_ticket, ticket.repo)
        link_tickets = ticket.link_tickets
      else
        return 0
      end
      link_tickets.count
    end

    def exclude_private_repos
      tickets = Ticket.not_internal_repo
      tickets = tickets.where(repos: { public: params[:repo_type] }) if params[:repo_type].present?
      filter(tickets, nil, 'community')
    end

    def sort_for_team(tickets)
      if params[:kanban_column_ids].present?
        tickets = tickets.order('kanban_column_ticket_refs.sort desc')
      else
        sort_key, sort_way = (params[:sort] || '').split(' ')
        sort_way =  params[:direction].presence || sort_way
        sort_way = sort_way.in?(%w[desc asc DESC ASC]) ? sort_way : 'DESC'
        if sort_key.in?(%w[created_at updated_at deadline plan_started_at finished_at started_at])
          condition = "\"tickets\".#{sort_key} #{sort_way}"
        elsif sort_key == 'assignee_id'
          condition = "\"tickets\".assignee_id #{sort_way}, \"tickets\".plan_started_at ASC"
        elsif sort_key == 'gantt_tree'
          condition = '"tickets".parent_id ASC, "tickets".sort DESC'
        elsif sort_key == 'mp_deadline'
          condition = "\"tickets\".deadline #{sort_way}, \"tickets\".created_at desc"
        elsif sort_key == 'mp_created_at'
          condition = "\"tickets\".created_at #{sort_way}"
        elsif sort_key == 'priority'
          condition = "tickets.priority #{sort_way}, tickets.state_int DESC, tickets.created_at DESC"
        elsif sort_key.present? && sort_key.in?(Ticket.column_names)
          condition = "\"tickets\".\"state_int\" DESC, \"tickets\".#{sort_key} #{sort_way}, \"tickets\".\"created_at\" DESC"
        elsif params[:scope].to_s == 'my-favorite'
          condition = 'ticket_collections.created_at desc'
        else
          condition = '"tickets"."state_int" DESC, "tickets".priority DESC, "tickets"."created_at" DESC'
        end

        tickets.except(:order).order(condition)
      end
    end

    def ticket_children_idents(ticket)
      parents_id = [ ticket.id ]
      idents = [ ticket.ident ]
      root_id = ticket.root_id.zero? ? ticket.id : ticket.root_id
      Ticket.where(team_id: ticket.team_id, root_id:).order(depth: :asc).each do |ticket|
        if parents_id.include? ticket.parent_id
          parents_id << ticket.id
          idents << ticket.ident
        end
      end
      idents
    end

    private

    def filter(tickets, belongs_to = nil, destination = nil)
      return ::Ticket.none if tickets.nil?
      tickets = scope(tickets) unless params[:scope].to_s == 'my-tickets' && belongs_to.is_a?(Team)
      tickets = filter_by_ticket_state_id(tickets)

      if params[:ticket_type_id].present? && params[:ticket_type_id] != 'all'
        tickets = tickets.where(ticket_type_id: params[:ticket_type_id])
      end

      if params[:repo_id].present? && (params[:repo_id].is_a?(Array) || Gitskiff::Regex.only_number_regex =~ params[:repo_id].to_s)
        tickets = tickets.where(repo_id: params[:repo_id])
      end

      tickets = filter_by_state_category(tickets)

      tickets = tickets.where(branch: params[:branch]) if params[:branch].present?

      tickets = tickets.where(author_id: params[:author_id]) if params[:author_id].present?

      single_label_name = params[:single_label_text].presence
      if single_label_name
        if belongs_to.respond_to?(:labels)
          labels = !belongs_to.is_a?(Team) && belongs_to.in_team? ? belongs_to.team.labels : belongs_to.labels
          label_ids = labels.where(name: single_label_name).pluck(:id)
          tickets = tickets.tagged_with_label_ids(label_ids)
        end
      end

      params_label_name = params[:label_name].presence || params[:labels].presence || params[:label_text].presence
      if params_label_name
        params_label_name = params_label_name.is_a?(Array) ? params_label_name : params_label_name.split(',')
        if belongs_to.respond_to?(:labels)
          labels = !belongs_to.is_a?(Team) && belongs_to.in_team? ? belongs_to.team.labels : belongs_to.labels
          label_ids = labels.where(name: params_label_name).pluck(:id)
          tickets = tickets.tagged_with_label_ids(label_ids)
        else
          tickets = tickets.tagged_with_labels(params_label_name)
        end
      end

      tickets = filter_by_label(tickets)
      tickets = filter_by_single_label(tickets)

      assignee_ids = params[:assignee_ids].presence || params[:assignee_id]
      tickets = tickets.where(assignee_id: assignee_ids) if assignee_ids.present?

      tickets = filter_by_milestone(tickets, belongs_to) if params[:milestone_id].present?

      tickets = filter_by_project(tickets, belongs_to) if params[:project_id].present?

      if params[:top_level].present? && Ticket::ALL_TOP_LEVELS.include?(params[:top_level].to_i)
        tickets = tickets.where(top_level: params[:top_level])
      end

      tickets = tickets.where(priority: params[:priority]) if params[:priority].present?

      if params[:collaborator_ids].present?
        tickets = tickets.joins(:ticket_collaborators).where('"ticket_collaborators".user_id IN (?)', params[:collaborator_ids])
      end

      if params[:scrum_sprint_ids].present?
        tickets = tickets.where(tickets: { scrum_sprint_id: params[:scrum_sprint_ids] })
      end

      if params[:scrum_version_ids].present?
        tickets = tickets.where(tickets: { scrum_version_id: params[:scrum_version_ids] })
      end

      tickets = filter_by_kanban(tickets, belongs_to) if params[:kanban_column_ids].present? || params[:kanban_ids].present?

      tickets = filter_by_date(tickets, 'created_at')
      tickets = filter_by_date(tickets, 'plan_started_at')
      tickets = filter_by_date(tickets, 'deadline')
      tickets = filter_by_date(tickets, 'finished_at')

      tickets = case params[:deadline_type]
                when 'today'
               today = Date.today
               tickets.where('plan_started_at <= ? AND deadline >= ?', Time.now.end_of_day, today)
                when 'week'
               start_of_week = Date.today.beginning_of_week(:monday)
               end_of_week = Date.today.end_of_week(:monday)
               tickets1 = tickets.where('"tickets".plan_started_at BETWEEN ? AND ?', start_of_week, Time.now.end_of_week)
               tickets2 = tickets.where('"tickets".deadline BETWEEN ? AND ?', start_of_week, Time.now.end_of_week)
               tickets3 = tickets.where('"tickets".plan_started_at < ? AND "tickets".deadline > ?', start_of_week, end_of_week)
               tickets.from("(#{tickets1.to_sql} UNION #{tickets2.to_sql} UNION #{tickets3.to_sql}) AS tickets")
                when 'month'
               tickets.where('"tickets".deadline >= ? and "tickets".deadline <= ?', Time.now.beginning_of_month, Time.now.end_of_month)
                when 'expired'
               tickets.where('"tickets".deadline < ? and ("tickets".finished_at is null OR "tickets".finished_at > "tickets".deadline)', Time.now)
                when 'not_expired'
               tickets.where('"tickets".deadline > ?', Time.now)
                when 'none'
               tickets.where(deadline: nil)
                else
               tickets
                end

      tickets = tickets.where(parent_id: 0) if params[:filter_child].to_i.positive?

      tickets = tickets.where(parent_id: params[:parent_id]) if params[:parent_id].present?

      tickets = tickets.where(root_id: params[:root_id]) if params[:root_id].present?

      tickets = filter_by_ticket_type_category(tickets) if params[:ticket_type_category].present?

      tickets = filter_by_custom_condition(belongs_to, tickets, params[:custom_conditions]) if params[:custom_conditions].present? && belongs_to.is_a?(Team)

      if destination == 'community'
        tickets = sort_for_community(tickets)
      else
        tickets = sort_for_team(tickets)
      end

      tickets = filter_by_search_text(belongs_to, tickets)

      tickets = tickets.from('tickets USE INDEX(index_on_tickets_eid_pgid_sint_priority_created_at)') if belongs_to.is_a?(Team) && params[:project_id].present?
      tickets
    end

    def sort_for_community(tickets)
      scope = tickets.except(:order).order('tickets.top_level DESC')
      case params[:sort]
      when 'newest' then scope.order('tickets.created_at DESC')
      when 'oldest' then scope.order('tickets.created_at ASC')
      when 'recently_updated' then scope.order('tickets.updated_at DESC')
      when 'last_updated' then scope.order('tickets.updated_at ASC')
      when 'high_priority' then scope.order('tickets.priority DESC')
      when 'low_priority' then scope.order('tickets.priority ASC')
      else
        tickets.order('"tickets"."state_int" DESC, "tickets".top_level DESC, "tickets"."created_at" DESC')
      end
    end

    def scope(tickets)
      case params[:scope].to_s
      when 'assigned-to-me'
        tickets.assigned(current_user)
      when 'created-by-me'
        tickets.authored(current_user)
      when 'collaborators-by-me'
        tickets.joins(:collaborators).where(users: { id: current_user.id })
      when 'cared-by-me'
        tickets.cared(current_user)
      when 'my-tickets'
        my_ticket_ids = tickets.my_ticket_ids(current_user)
        tickets = tickets.where(id: my_ticket_ids)
      when 'no-assigned'
        tickets.no_assigned
      when 'my-favorite'
        tickets.joins(:ticket_collections).where('ticket_collections.user_id = ?', current_user.id)
      else
        tickets
      end
    end

    def filter_by_project(tickets, belongs_to)
      return tickets if params[:project_id].blank?

      if params[:project_id] == 'all'
        if belongs_to.is_a?(Team) || (belongs_to.respond_to?(:team_id) && !belongs_to.team_id.zero?)
          tickets.joins(:project)
        else
          ::Ticket.none
        end
      elsif params[:project_id].present? && params[:project_id] != 'everything'
        tickets.where(project_id: params[:project_id])
      else
        tickets
      end
    end

    def filter_by_kanban(tickets, belongs_to = nil)
      return tickets if params[:kanban_column_ids].blank? && params[:kanban_ids].blank?

      team_id = belongs_to.is_a?(Team) ? belongs_to.id : (belongs_to.team_id rescue 0)
      return tickets if team_id.zero?
      tickets = tickets.joins(:kanban_column_ticket_refs)
      tickets = tickets.where(kanban_column_ticket_refs: { kanban_id: params[:kanban_ids] }) if params[:kanban_ids].present?
      tickets = tickets.where(kanban_column_ticket_refs: { kanban_column_id: params[:kanban_column_ids] }) if params[:kanban_column_ids].present?
      tickets
    end

    def filter_by_milestone(tickets, belongs_to = nil)
      return tickets if params[:milestone_id].blank?
      if 'active' == params[:milestone_id]
        if belongs_to.is_a?(Team) || (belongs_to.respond_to?(:team_id) && !belongs_to.team_id.zero?)
          tickets.joins(:milestone).where(milestones: { state: 'active' })
        else
          tickets.joins(:milestone).where(tickets: { milestone_id: params[:milestone_id] }, milestones: { state: 'active' })
        end
      else
        tickets.where(milestone_id: params[:milestone_id])
      end
    end

    def filter_by_date(tickets, field)
      start_time = params["#{field}_start"]
      end_time = params["#{field}_end"]
      return tickets if start_time.blank? || end_time.blank?
      start_time = (Time.parse(start_time) rescue nil) || start_time if start_time.present?
      tickets.where("\"tickets\".#{field} >= ? and \"tickets\".#{field} <= ?", start_time, Date.parse(end_time).end_of_day) rescue tickets
    end

    def filter_by_security_hole(tickets, repo)
      user_classification = Ticket.user_classification_for_security(current_user, repo)
      return tickets if Ticket::AUTHORIZED == user_classification

      return tickets unless [ Ticket::ANONYMITY, Ticket::VISITOR ].include?(user_classification)

      tickets.send("filter_security_for_#{user_classification}", current_user)
    end

    def filter_by_label(tickets)
      return tickets if params[:label_ids].blank?

      label_ids = params[:label_ids].is_a?(Array) ? params[:label_ids].join(',') : params[:label_ids].to_s
      if label_ids == '0'
        tickets.joins('LEFT JOIN label_ticket_refs ON "label_ticket_refs"."ticket_id" = "tickets"."id"')
          .where(label_ticket_refs: { ticket_id: nil })
      else
        ids = label_ids.split(',').map(&:to_i)
        tickets.tagged_with_label_ids(ids)
      end
    end

    def filter_by_single_label(tickets)
      return tickets if params[:single_label_id].blank?
      label_id = params[:single_label_id]
      if label_id == '0'
        tickets.joins('LEFT JOIN label_ticket_refs ON "label_ticket_refs"."ticket_id" = "tickets"."id"')
              .where(label_ticket_refs: { ticket_id: nil })
      else
        tickets.tagged_with_label_ids(label_id)
      end
    end

    def filter_by_search_text(belongs_to, tickets)
      search_text = params[:search].presence || params[:ticket_search]
      return tickets if search_text.blank?

      if belongs_to.is_a?(Team) && ticket_state_ids.blank?
        tickets.team_fuzzy_search(search_text)
      else
        tickets.fuzzy_search(search_text)
      end
    end

    def filter_by_ticket_state_id(tickets)
      return tickets if ticket_state_ids.blank?
      tickets.where(ticket_state_id: ticket_state_ids)
    end

    def filter_by_state_category(tickets)
      return tickets if params[:state].blank? || params[:state] == 'all'
      states = params[:state].is_a?(Array) ? params[:state] : (params[:state].to_s.split(',') rescue [])

      states_int = states.map do |state|
        Ticket::STATE_INT[state.to_s]
      end.uniq.compact

      return tickets if states_int.blank?
      tickets.where(state_int: states_int)
    end

    def filter_by_ticket_type_category(tickets)
      return tickets unless params[:ticket_type_category].present?

      ticket_type_categories = params[:ticket_type_category].is_a?(Array) ? params[:ticket_type_category] : [ params[:ticket_type_category] ]

      if (TicketType::TICKET_TYPE_CATEGORY_MAPS.keys & ticket_type_categories).present?
        ticket_type_categories = ticket_type_categories.map { |c| TicketType::TICKET_TYPE_CATEGORY_MAPS[c] }.uniq.compact

        return tickets.where(ticket_type_category: ticket_type_categories)
      end

      ticket_type_categories = TicketType::CATEGORY_INT_TO_STRING_MAPS.keys & params[:ticket_type_category].map(&:to_i)

      return tickets unless ticket_type_categories.present?

      tickets.where(ticket_type_category: ticket_type_categories)
    end

    def ticket_state_ids
      ticket_state_ids = params[:ticket_state_ids].presence || params[:ticket_state_id]
      ticket_state_ids == 'all' ? [] : ticket_state_ids
    end

    def filter_by_custom_condition(team, tickets, custom_conditions)
      ticket_ids = tickets&.pluck(:id)
      return tickets if custom_conditions.blank? || ticket_ids.blank?
      ticket_extras = team.ticket_extras.where(ticket_id: ticket_ids)
      return ::Ticket.none if ticket_extras.blank?
      filtered_ticket_ids = []
      custom_conditions.each_with_index do |condition, index|
        ticket_field_id = condition[:ticket_field_id].to_i
        ticket_field_type = condition[:ticket_field_type].to_i
        comparator = condition[:comparator]
        value = condition[:value]
        case comparator
        when FilterCondition::CONTAINS
          if [ 'multi_select', 'checkbox', 'multiple_choice_member_type' ].include?(ticket_field_type)
            value = value.is_a?(Array) ? value.map(&:to_i) : value.split(',').map(&:to_i)
            filtered_ticket_ids[index] = ticket_extras.where(ticket_field_id:, value_int: value).pluck(:ticket_id)
          end
        when FilterCondition::NOT_CONTAIN
          if [ 'multi_select', 'checkbox' ].include?(ticket_field_type)
            value = value.is_a?(Array) ? value.map(&:to_i) : value.split(',').map(&:to_i)
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int NOT IN (?)', ticket_field_id, value).pluck(:ticket_id)
          end
        when FilterCondition::LESS_THAN
          case ticket_field_type
          when 'int_input'
            value = value.to_i
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int < ?', ticket_field_id, value).pluck(:ticket_id)
          when 'float_input'
            value = value.to_f
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_float < ?', ticket_field_id, value).pluck(:ticket_id)
          when 'date_select'
            value = Time.parse(value) rescue nil
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_date < ?', ticket_field_id, value).pluck(:ticket_id)
          end
        when FilterCondition::GREATER_THAN
          case ticket_field_type
          when 'int_input'
            value = value.to_i
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int > ?', ticket_field_id, value).pluck(:ticket_id)
          when 'float_input'
            value = value.to_f
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_float > ?', ticket_field_id, value).pluck(:ticket_id)
          when 'date_select'
            value = Time.parse(value) rescue nil
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_date > ?', ticket_field_id, value).pluck(:ticket_id)
          end
        when FilterCondition::GREATER_THAN_OR_EQUAL
          case ticket_field_type
          when 'int_input'
            value = value.to_i
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int >= ?', ticket_field_id, value).pluck(:ticket_id)
          when 'float_input'
            value = value.to_f
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_float >= ?', ticket_field_id, value).pluck(:ticket_id)
          when 'date_select'
            value = Time.parse(value) rescue nil
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_date >= ?', ticket_field_id, value).pluck(:ticket_id) unless value.blank?
          end
        when FilterCondition::LESS_THAN_OR_EQUAL
          case ticket_field_type
          when 'int_input'
            value = value.to_i
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int <= ?', ticket_field_id, value).pluck(:ticket_id)
          when 'float_input'
            value = value.to_f
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_float <= ?', ticket_field_id, value).pluck(:ticket_id)
          when 'date_select'
            value = Time.parse(value) rescue nil
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_date <= ?', ticket_field_id, value).pluck(:ticket_id)
          end
        when FilterCondition::EQUAL
          if [ 'mono_select', 'radio', 'radio_member_type' ].include?(ticket_field_type)
            value = value.to_i
            filtered_ticket_ids[index] = ticket_extras.where(ticket_field_id:, value_int: value).pluck(:ticket_id)
          end
        when FilterCondition::NOT_EQUAL
          if [ 'mono_select', 'radio' ].include?(ticket_field_type)
            value = value.to_i
            filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int != ?', ticket_field_id, value).pluck(:ticket_id)
          end
        when FilterCondition::BETWEEN
          if 'date_select' == ticket_field_type
            before_value, after_value = value.split('-')
            before_value = Time.parse(before_value) rescue nil
            after_value = Time.parse(after_value) rescue nil
            if before_value.present? && after_value.present?
              filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_date >= ? AND value_date <= ?', ticket_field_id, before_value, after_value).pluck(:ticket_id)
            end
          end
          if 'int_input' == ticket_field_type
            before_value, after_value = value.split('-')
            before_value, after_value = after_value, before_value if before_value > after_value
            if before_value.present? && after_value.present? && before_value.to_i <= after_value.to_i
              filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_int >= ? AND value_int <= ?', ticket_field_id, before_value, after_value).pluck(:ticket_id)
            end
          end
          if 'float_input' == ticket_field_type
            before_value, after_value = value.split('-').map(&:to_f)
            before_value, after_value = after_value, before_value  if before_value > after_value

            unless before_value == after_value
              filtered_ticket_ids[index] = ticket_extras.where('ticket_field_id = ? AND value_float >= ? AND value_float <= ?', ticket_field_id, before_value, after_value).pluck(:ticket_id)
            end
          end
        end
        return ::Ticket.none unless filtered_ticket_ids[index].present?
      end
      return tickets unless filtered_ticket_ids.present?
      valid_ticket_ids = filtered_ticket_ids.first
      (1...filtered_ticket_ids.size).each do |index|
        valid_ticket_ids = valid_ticket_ids & filtered_ticket_ids[index]
      end
      valid_ticket_ids = valid_ticket_ids.uniq
      tickets = tickets.where(id: valid_ticket_ids)
      tickets
    end
  end
end
