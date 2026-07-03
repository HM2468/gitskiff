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
        tickets = tickets.overdue_tickets.or(
          Ticket.joins("INNER JOIN field_values fv_dl ON fv_dl.ticket_id = tickets.id AND fv_dl.field_id = (SELECT id FROM fields WHERE field_key = 'cf_deadline' LIMIT 1)")
                .where('fv_dl.value_dt >= ? AND fv_dl.value_dt <= ?', Time.now.beginning_of_day, Time.now.end_of_day)
        )
      when 'week'
        tickets = tickets.joins("INNER JOIN field_values fv_dl ON fv_dl.ticket_id = tickets.id AND fv_dl.field_id = (SELECT id FROM fields WHERE field_key = 'cf_deadline' LIMIT 1)")
                         .where('fv_dl.value_dt >= ? AND fv_dl.value_dt <= ?', Time.now.beginning_of_week, Time.now.end_of_week)
      when 'overdue'
        tickets = tickets.overdue_tickets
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
        ticket.link_tickets
                     else
        return ::Ticket.none
                     end
      link_tickets = sort_for_team(link_tickets)

      refs_map = ticket.ticket_links.index_by(&:target_id)

      link_tickets.each do |ticket|
        ref = refs_map[ticket.id] || {}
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
        if sort_key.in?(%w[created_at updated_at])
          condition = "\"tickets\".#{sort_key} #{sort_way}"
        elsif sort_key.in?(%w[deadline plan_started_at finished_at started_at])
          fkey = { 'deadline' => 'cf_deadline', 'plan_started_at' => 'cf_plan_started_at',
                   'finished_at' => 'cf_finished_at', 'started_at' => 'cf_started_at' }[sort_key]
          tickets = tickets.joins("LEFT JOIN field_values fv_sort ON fv_sort.ticket_id = tickets.id AND fv_sort.field_id = (SELECT id FROM fields WHERE field_key = '#{fkey}' LIMIT 1)")
          condition = "fv_sort.value_dt #{sort_way} NULLS LAST"
        elsif sort_key == 'assignee_id'
          condition = "\"tickets\".assignee_id #{sort_way}"
        elsif sort_key == 'gantt_tree'
          condition = '"tickets".parent_id ASC, "tickets".sort DESC'
        elsif sort_key == 'mp_deadline'
          tickets = tickets.joins("LEFT JOIN field_values fv_dl ON fv_dl.ticket_id = tickets.id AND fv_dl.field_id = (SELECT id FROM fields WHERE field_key = 'cf_deadline' LIMIT 1)")
          condition = "fv_dl.value_dt #{sort_way} NULLS LAST, \"tickets\".created_at desc"
        elsif sort_key == 'mp_created_at'
          condition = "\"tickets\".created_at #{sort_way}"
        elsif sort_key == 'priority'
          condition = "tickets.priority_id #{sort_way}, tickets.state_id DESC, tickets.created_at DESC"
        elsif sort_key.present? && sort_key.in?(Ticket.column_names)
          condition = "\"tickets\".\"state_id\" DESC, \"tickets\".#{sort_key} #{sort_way}, \"tickets\".\"created_at\" DESC"
        elsif params[:scope].to_s == 'my-favorite'
          condition = 'ticket_collections.created_at desc'
        else
          condition = '"tickets"."state_id" DESC, "tickets".priority_id DESC, "tickets"."created_at" DESC'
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
      tickets = filter_by_state_id(tickets)

      if params[:ticket_type_id].present? && params[:ticket_type_id] != 'all'
        tickets = tickets.where(type_id: params[:ticket_type_id])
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

      tickets = tickets.where(priority_id: params[:priority]) if params[:priority].present?

      if params[:collaborator_ids].present?
        tickets = tickets.joins(:ticket_collaborators).where('"ticket_collaborators".user_id IN (?)', params[:collaborator_ids])
      end

      tickets = filter_by_kanban(tickets, belongs_to) if params[:kanban_column_ids].present? || params[:kanban_ids].present?

      tickets = filter_by_date(tickets, 'created_at')
      tickets = filter_by_field_date(tickets, 'cf_deadline')
      tickets = filter_by_field_date(tickets, 'cf_plan_started_at')
      tickets = filter_by_field_date(tickets, 'cf_finished_at')

      tickets = filter_by_deadline_type(tickets, params[:deadline_type]) if params[:deadline_type].present?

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

      tickets
    end

    def sort_for_community(tickets)
      scope = tickets.except(:order)
      case params[:sort]
      when 'newest' then scope.order('tickets.created_at DESC')
      when 'oldest' then scope.order('tickets.created_at ASC')
      when 'recently_updated' then scope.order('tickets.updated_at DESC')
      when 'last_updated' then scope.order('tickets.updated_at ASC')
      when 'high_priority' then scope.order('tickets.priority_id DESC')
      when 'low_priority' then scope.order('tickets.priority_id ASC')
      else
        tickets.order('"tickets"."state_id" DESC, "tickets"."created_at" DESC')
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

    def filter_by_kanban(tickets, belongs_to = nil)
      return tickets if params[:kanban_column_ids].blank? && params[:kanban_ids].blank?

      team_id = belongs_to.is_a?(Team) ? belongs_to.id : (belongs_to.team_id rescue 0)
      return tickets if team_id.zero?
      tickets = tickets.joins(kanban_column_ticket_refs: :kanban_column)
      tickets = tickets.where(kanban_columns: { kanban_id: params[:kanban_ids] }) if params[:kanban_ids].present?
      tickets = tickets.where(kanban_column_ticket_refs: { kanban_column_id: params[:kanban_column_ids] }) if params[:kanban_column_ids].present?
      tickets
    end

    def filter_by_date(tickets, field)
      start_time = params["#{field}_start"]
      end_time   = params["#{field}_end"]
      return tickets if start_time.blank? || end_time.blank?
      start_time = (Time.parse(start_time) rescue nil) || start_time
      tickets.where("\"tickets\".#{field} >= ? AND \"tickets\".#{field} <= ?", start_time, Date.parse(end_time).end_of_day) rescue tickets
    end

    def filter_by_field_date(tickets, field_key)
      param_prefix = field_key.sub(/^cf_/, '')
      start_time = params["#{param_prefix}_start"]
      end_time   = params["#{param_prefix}_end"]
      return tickets if start_time.blank? || end_time.blank?
      start_t = (Time.parse(start_time) rescue nil)
      end_t   = (Date.parse(end_time).end_of_day rescue nil)
      return tickets unless start_t && end_t
      tickets.joins("INNER JOIN field_values fv_#{param_prefix} ON fv_#{param_prefix}.ticket_id = tickets.id AND fv_#{param_prefix}.field_id = (SELECT id FROM fields WHERE field_key = '#{field_key}' LIMIT 1)")
             .where("fv_#{param_prefix}.value_dt >= ? AND fv_#{param_prefix}.value_dt <= ?", start_t, end_t)
    end

    def filter_by_deadline_type(tickets, deadline_type)
      dl_join = "LEFT JOIN field_values fv_dl ON fv_dl.ticket_id = tickets.id AND fv_dl.field_id = (SELECT id FROM fields WHERE field_key = 'cf_deadline' LIMIT 1)"
      ps_join = "LEFT JOIN field_values fv_ps ON fv_ps.ticket_id = tickets.id AND fv_ps.field_id = (SELECT id FROM fields WHERE field_key = 'cf_plan_started_at' LIMIT 1)"
      ft_join = "LEFT JOIN field_values fv_ft ON fv_ft.ticket_id = tickets.id AND fv_ft.field_id = (SELECT id FROM fields WHERE field_key = 'cf_finished_at' LIMIT 1)"
      case deadline_type
      when 'today'
        today = Date.today
        tickets.joins(ps_join).joins(dl_join)
               .where('fv_ps.value_dt <= ? AND fv_dl.value_dt >= ?', Time.now.end_of_day, today)
      when 'week'
        start_of_week = Date.today.beginning_of_week(:monday)
        end_of_week   = Date.today.end_of_week(:monday)
        t1 = tickets.joins(ps_join).where('fv_ps.value_dt BETWEEN ? AND ?', start_of_week, Time.now.end_of_week)
        t2 = tickets.joins(dl_join).where('fv_dl.value_dt BETWEEN ? AND ?', start_of_week, Time.now.end_of_week)
        t3 = tickets.joins(ps_join).joins(dl_join)
                    .where('fv_ps.value_dt < ? AND fv_dl.value_dt > ?', start_of_week, end_of_week)
        tickets.from("(#{t1.to_sql} UNION #{t2.to_sql} UNION #{t3.to_sql}) AS tickets")
      when 'month'
        tickets.joins(dl_join)
               .where('fv_dl.value_dt >= ? AND fv_dl.value_dt <= ?', Time.now.beginning_of_month, Time.now.end_of_month)
      when 'expired'
        tickets.joins(dl_join).joins(ft_join)
               .where('fv_dl.value_dt < ? AND (fv_ft.value_dt IS NULL OR fv_ft.value_dt > fv_dl.value_dt)', Time.now)
      when 'not_expired'
        tickets.joins(dl_join).where('fv_dl.value_dt > ?', Time.now)
      when 'none'
        tickets.where('NOT EXISTS (SELECT 1 FROM field_values WHERE ticket_id = tickets.id AND field_id = (SELECT id FROM fields WHERE field_key = \'cf_deadline\' LIMIT 1))')
      else
        tickets
      end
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

    def filter_by_state_id(tickets)
      return tickets if ticket_state_ids.blank?
      tickets.where(state_id: ticket_state_ids)
    end

    def filter_by_state_category(tickets)
      return tickets if params[:state].blank? || params[:state] == 'all'
      states = params[:state].is_a?(Array) ? params[:state] : (params[:state].to_s.split(',') rescue [])

      states_int = states.map do |state|
        Ticket::STATE_INT[state.to_s]
      end.uniq.compact

      return tickets if states_int.blank?
      tickets.where(state_id: states_int)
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

      fv_base = FieldValue.where(ticket_id: ticket_ids)
      filtered_ticket_ids = []

      custom_conditions.each_with_index do |condition, index|
        field_id      = condition[:ticket_field_id].to_i
        field_type    = condition[:ticket_field_type].to_s
        comparator    = condition[:comparator]
        value         = condition[:value]
        fv            = fv_base.where(field_id:)

        filtered_ticket_ids[index] =
          case comparator
          when TicketViewCondition::CONTAINS
            case field_type
            when 'user'
              ids = value.is_a?(Array) ? value.map(&:to_i) : value.to_s.split(',').map(&:to_i)
              fv.where(value_int: ids).pluck(:ticket_id)
            when 'multi_enum'
              ids = value.is_a?(Array) ? value.map(&:to_s) : value.to_s.split(',')
              ids.flat_map { |id| fv.where('value_text LIKE ?', "%#{id}%").pluck(:ticket_id) }.uniq
            when 'text', 'textarea'
              fv.where('value_text LIKE ?', "%#{value}%").pluck(:ticket_id)
            end
          when TicketViewCondition::NOT_CONTAIN
            case field_type
            when 'multi_enum'
              ids = value.is_a?(Array) ? value.map(&:to_s) : value.to_s.split(',')
              all_ids = fv.pluck(:ticket_id)
              matched = ids.flat_map { |id| fv.where('value_text LIKE ?', "%#{id}%").pluck(:ticket_id) }.uniq
              (all_ids - matched).uniq
            when 'text', 'textarea'
              fv.where('value_text NOT LIKE ?', "%#{value}%").pluck(:ticket_id)
            end
          when TicketViewCondition::LESS_THAN
            t = (Time.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num < ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt < ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::GREATER_THAN
            t = (Time.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num > ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt > ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::GREATER_THAN_OR_EQUAL
            t = (Time.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num >= ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt >= ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::LESS_THAN_OR_EQUAL
            t = (Time.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num <= ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt <= ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::EQUAL
            case field_type
            when 'enum', 'relation' then fv.where(value_int: value.to_i).pluck(:ticket_id)
            when 'boolean' then fv.where(value_bool: ActiveModel::Type::Boolean.new.cast(value)).pluck(:ticket_id)
            when 'date', 'datetime'
              t = Time.parse(value.to_s) rescue nil
              t ? fv.where(value_dt: t.beginning_of_day..t.end_of_day).pluck(:ticket_id) : []
            end
          when TicketViewCondition::NOT_EQUAL
            case field_type
            when 'enum' then fv.where.not(value_int: value.to_i).pluck(:ticket_id)
            end
          when TicketViewCondition::BETWEEN
            case field_type
            when 'date', 'datetime'
              parts = value.to_s.split('-', 2)
              b = Time.parse(parts[0].to_s) rescue nil
              a = Time.parse(parts[1].to_s) rescue nil
              b && a ? fv.where('value_dt >= ? AND value_dt <= ?', b, a).pluck(:ticket_id) : []
            when 'number'
              parts = value.to_s.split('-', 2).map(&:to_f)
              b, a  = parts.minmax
              fv.where('value_num >= ? AND value_num <= ?', b, a).pluck(:ticket_id)
            end
          end

        return ::Ticket.none unless filtered_ticket_ids[index].present?
      end

      return tickets unless filtered_ticket_ids.present?

      valid_ticket_ids = filtered_ticket_ids.first
      (1...filtered_ticket_ids.size).each { |i| valid_ticket_ids &= filtered_ticket_ids[i] }
      tickets.where(id: valid_ticket_ids.uniq)
    end
  end
end
