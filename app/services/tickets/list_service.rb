module Tickets
  class ListService
    include PunditCan
    attr_reader :current_user, :params

    class ListServiceError < StandardError; end

    def initialize(user, params = {})
      @current_user = user
      @params = params.with_indifferent_access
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
        tickets = tickets.overdue_tickets(local_today).or(
          Ticket.joins(field_value_join_sql('cf_deadline', 'fv_dl', join_type: 'INNER JOIN'))
                .where(fv_dl: { value_dt: LocalDay.day_range(local_today) })
        )
      when 'week'
        tickets = tickets.joins(field_value_join_sql('cf_deadline', 'fv_dl', join_type: 'INNER JOIN'))
                         .where(fv_dl: { value_dt: LocalDay.day_range(local_today.beginning_of_week, local_today.end_of_week) })
      when 'overdue'
        tickets = tickets.overdue_tickets(local_today)
      end

      filter(tickets, team)
    end

    def repo_issues(repo, destination = 'community')
      team = repo.team
      if !repo.visibility_public? && team.present? && current_user.present? && can?(current_user, :access, team)
        tickets = TeamPolicy::Scope.new(current_user, team).resolve_repo_issues(repo)
        filter(tickets, repo, destination)
      elsif can?(current_user, :read_ticket, repo)
        filter(repo.issues, repo, destination)
      else
        ::Ticket.none
      end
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

    # Tickets related to the user that they can still read: team tickets via
    # the team ticket policy, plus issues of non-team repos that are public or
    # that the user owns / collaborates on. Trashed tickets are excluded.
    def user_tickets
      readable = current_user.teams.map { |team| TeamPolicy::Scope.new(current_user, team).resolve_my_tickets }
      readable << Ticket.active.where(team_id: 0)
                        .joins('INNER JOIN repos ON repos.id = tickets.repo_id')
                        .where('repos.visibility = :public OR repos.id IN (:repo_ids)',
                               public: 'public', repo_ids: current_user.repos.select(:id))
      tickets = readable.map { |r| Ticket.where(id: r.select(:id)) }.reduce { |acc, cond| acc.or(cond) }
      tickets = tickets.joins(:repo).where(repos: { public: params[:repo_type] }) if params[:repo_type].present?
      filter(tickets, nil, 'community')
    end

    def exclude_private_repos
      tickets = Ticket.not_internal_repo
      tickets = tickets.where(repos: { public: params[:repo_type] }) if params[:repo_type].present?
      filter(tickets, nil, 'community')
    end

    def sort_for_team(tickets)
      sort_key, sort_way = (params[:sort] || '').split(' ')
      sort_way =  params[:direction].presence || sort_way
      sort_way = sort_way.in?(%w[desc asc DESC ASC]) ? sort_way : 'DESC'
      if sort_key.in?(%w[created_at updated_at])
        condition = "\"tickets\".#{sort_key} #{sort_way}"
      elsif sort_key.in?(%w[deadline plan_started_at finished_at started_at])
        fkey = { 'deadline' => 'cf_deadline', 'plan_started_at' => 'cf_plan_started_at',
                 'finished_at' => 'cf_finished_at', 'started_at' => 'cf_started_at' }[sort_key]
        tickets = tickets.joins(field_value_join_sql(fkey, 'fv_sort'))
        condition = "fv_sort.value_dt #{sort_way} NULLS LAST"
      elsif sort_key == 'assignee_id'
        condition = "\"tickets\".assignee_id #{sort_way}"
      elsif sort_key == 'gantt_tree'
        condition = '"tickets".parent_id ASC, "tickets".sort DESC'
      elsif sort_key == 'mp_deadline'
        tickets = tickets.joins(field_value_join_sql('cf_deadline', 'fv_dl'))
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

    def ticket_children_idents(ticket)
      parents_id = [ ticket.id ]
      idents = [ ticket.ident ]
      root_id = ticket.root_id.zero? ? ticket.id : ticket.root_id
      Ticket.where(team_id: ticket.team_id, root_id:).includes(:ticket_type).order(depth: :asc).each do |ticket|
        if parents_id.include? ticket.parent_id
          parents_id << ticket.id
          idents << ticket.ident
        end
      end
      idents
    end

    private

    # Day boundaries follow the viewer (params[:time_zone], from
    # viewer_time_zone); ticket date fields store calendar days (LocalDay).
    def viewer_zone = LocalDay.zone(params[:time_zone])

    def local_today = LocalDay.today(viewer_zone)

    def filter(tickets, belongs_to = nil, destination = nil)
      return ::Ticket.none if tickets.nil?
      tickets = scope(tickets) unless params[:scope].to_s == 'my-tickets' && belongs_to.is_a?(Team)
      tickets = filter_by_state_id(tickets)

      if params[:ticket_type_id].present? && params[:ticket_type_id] != 'all'
        tickets = tickets.where(field_set_id: params[:ticket_type_id])
      end

      if params[:repo_id].present? && (params[:repo_id].is_a?(Array) || Gitskiff::Regex::ONLY_DIGITS =~ params[:repo_id].to_s)
        tickets = tickets.where(repo_id: params[:repo_id])
      end

      tickets = filter_by_state_phase(tickets)

      tickets = tickets.where(branch: params[:branch]) if params[:branch].present?

      tickets = tickets.where(author_id: params[:author_id]) if params[:author_id].present?

      single_label_name = params[:single_label_text].presence
      if single_label_name
        if belongs_to.respond_to?(:labels)
          labels = !belongs_to.is_a?(Team) && belongs_to.team_scoped? ? belongs_to.team.labels : belongs_to.labels
          label_ids = labels.where(name: single_label_name).pluck(:id)
          tickets = tickets.tagged_with_label_ids(label_ids)
        end
      end

      params_label_name = params[:label_name].presence || params[:labels].presence || params[:label_text].presence
      if params_label_name
        params_label_name = params_label_name.is_a?(Array) ? params_label_name : params_label_name.split(',')
        if belongs_to.respond_to?(:labels)
          labels = !belongs_to.is_a?(Team) && belongs_to.team_scoped? ? belongs_to.team.labels : belongs_to.labels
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

      tickets = filter_by_date(tickets, 'created_at')
      tickets = filter_by_field_date(tickets, 'cf_deadline')
      tickets = filter_by_field_date(tickets, 'cf_plan_started_at')
      tickets = filter_by_field_date(tickets, 'cf_finished_at')

      tickets = filter_by_deadline_type(tickets, params[:deadline_type]) if params[:deadline_type].present?

      tickets = tickets.where(parent_id: 0) if params[:filter_child].to_i.positive?

      tickets = tickets.where(parent_id: params[:parent_id]) if params[:parent_id].present?

      tickets = tickets.where(root_id: params[:root_id]) if params[:root_id].present?

      tickets = filter_by_ticket_field_set_type(tickets) if params[:ticket_field_set_type].present?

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
      when 'collaborating-with-me'
        tickets.collaborating(current_user)
      when 'involving-me'
        tickets.involving(current_user)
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

    # tickets.<field> holds instants: the picked calendar days are the viewer's
    def filter_by_date(tickets, field)
      start_time = params["#{field}_start"]
      end_time   = params["#{field}_end"]
      return tickets if start_time.blank? || end_time.blank?
      first = Date.parse(start_time).in_time_zone(viewer_zone)
      last  = Date.parse(end_time).in_time_zone(viewer_zone).end_of_day
      tickets.where("\"tickets\".#{field} >= ? AND \"tickets\".#{field} <= ?", first, last)
    rescue Date::Error
      tickets
    end

    def filter_by_field_date(tickets, field_key)
      param_prefix = field_key.sub(/^cf_/, '')
      start_time = params["#{param_prefix}_start"]
      end_time   = params["#{param_prefix}_end"]
      return tickets if start_time.blank? || end_time.blank?
      start_t = (Time.zone.parse(start_time) rescue nil)
      end_t   = (Date.parse(end_time).end_of_day rescue nil)
      return tickets unless start_t && end_t
      tickets.joins(field_value_join_sql(field_key, "fv_#{param_prefix}", join_type: 'INNER JOIN'))
             .where("fv_#{param_prefix}.value_dt >= ? AND fv_#{param_prefix}.value_dt <= ?", start_t, end_t)
    end

    def filter_by_deadline_type(tickets, deadline_type)
      dl_join = field_value_join_sql('cf_deadline', 'fv_dl')
      ps_join = field_value_join_sql('cf_plan_started_at', 'fv_ps')
      ft_join = field_value_join_sql('cf_finished_at', 'fv_ft')
      case deadline_type
      when 'today'
        today = LocalDay.day_range(local_today)
        tickets.joins(ps_join).joins(dl_join)
               .where('fv_ps.value_dt <= ? AND fv_dl.value_dt >= ?', today.end, today.begin)
      when 'week'
        week = LocalDay.day_range(local_today.beginning_of_week(:monday), local_today.end_of_week(:monday))
        t1 = tickets.joins(ps_join).where('fv_ps.value_dt BETWEEN ? AND ?', week.begin, week.end)
        t2 = tickets.joins(dl_join).where('fv_dl.value_dt BETWEEN ? AND ?', week.begin, week.end)
        t3 = tickets.joins(ps_join).joins(dl_join)
                    .where('fv_ps.value_dt < ? AND fv_dl.value_dt > ?', week.begin, week.end)
        tickets.from("(#{t1.to_sql} UNION #{t2.to_sql} UNION #{t3.to_sql}) AS tickets")
      when 'month'
        tickets.joins(dl_join)
               .where(fv_dl: { value_dt: LocalDay.day_range(local_today.beginning_of_month, local_today.end_of_month) })
      when 'expired'
        tickets.joins(dl_join).joins(ft_join)
               .where('fv_dl.value_dt < ? AND (fv_ft.value_dt IS NULL OR fv_ft.value_dt > fv_dl.value_dt)',
                      LocalDay.day_start(local_today))
      when 'not_expired'
        tickets.joins(dl_join).where('fv_dl.value_dt >= ?', LocalDay.day_start(local_today))
      when 'none'
        tickets.where(no_field_value_exists_sql('cf_deadline'))
      else
        tickets
      end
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

      query = Search::Query.new(search_text, ticket: true)
      if query.mode == :ident
        ident_search(belongs_to, tickets, query.text)
      elsif query.mode == :fulltext && belongs_to.is_a?(Team)
        # The sort was already applied above; an explicit user sort survives,
        # the default sort yields to relevance.
        Search::Tickets::FullTextService.new(team: belongs_to)
                                        .apply(tickets, query, explicit_sort: params[:sort].present?)
      elsif belongs_to.is_a?(Team) && ticket_state_ids.blank?
        tickets.team_fuzzy_search(query.text)
      else
        tickets.fuzzy_search(query.text)
      end
    end

    # An ident is unique within a team: team lists and team repositories
    # look it up there. A personal repository's issues and a list across
    # teams (a user's tickets, one match per team at most) match it as is.
    def ident_search(belongs_to, tickets, text)
      team = belongs_to.is_a?(Repo) && belongs_to.team_scoped? ? belongs_to.team : belongs_to
      team.is_a?(Team) ? tickets.where_team_ident(team, text) : tickets.where_ident(text)
    end

    def filter_by_state_id(tickets)
      return tickets if ticket_state_ids.blank?
      tickets.where(state_id: ticket_state_ids)
    end

    def filter_by_state_phase(tickets)
      return tickets if params[:state].blank? || params[:state] == 'all'
      states = params[:state].is_a?(Array) ? params[:state] : (params[:state].to_s.split(',') rescue [])

      # Map phase strings (e.g. 'not_started', 'resolved') to state IDs
      state_ids = TicketState.where(phase: states).pluck(:id)

      return tickets if state_ids.blank?
      tickets.where(state_id: state_ids)
    end

    def filter_by_ticket_field_set_type(tickets)
      return tickets unless params[:ticket_field_set_type].present?

      ticket_field_set_types = params[:ticket_field_set_type].is_a?(Array) ? params[:ticket_field_set_type] : [ params[:ticket_field_set_type] ]

      if (TicketType::TICKET_TYPE_MAPS.keys & ticket_field_set_types).present?
        ticket_field_set_types = ticket_field_set_types.map { |c| TicketType::TICKET_TYPE_MAPS[c] }.uniq.compact

        return tickets.joins(:ticket_type).where(ticket_types: { type_name: ticket_field_set_types })
      end

      ticket_field_set_types = ticket_field_set_types.filter_map do |category|
        TicketType::TICKET_TYPE_INT_TO_STRING_MAPS[category.to_i] || category.to_s.presence
      end.uniq

      return tickets unless ticket_field_set_types.present?

      tickets.joins(:ticket_type).where(ticket_types: { type_name: ticket_field_set_types })
    end

    def ticket_state_ids
      ticket_state_ids = params[:ticket_state_ids].presence || params[:ticket_state_id]
      ticket_state_ids == 'all' ? [] : ticket_state_ids
    end

    def filter_by_custom_condition(team, tickets, custom_conditions)
      ticket_ids = tickets&.pluck(:id)
      return tickets if custom_conditions.blank? || ticket_ids.blank?

      fv_base = TicketFieldValue.where(ticket_id: ticket_ids)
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
              ids = value.is_a?(Array) ? value.map(&:to_i) : value.to_s.split(',').map(&:to_i)
              fv.where('value_ints && ?', ids).pluck(:ticket_id).uniq
            when 'text', 'textarea'
              fv.where('value_text LIKE ?', "%#{value}%").pluck(:ticket_id)
            end
          when TicketViewCondition::NOT_CONTAIN
            case field_type
            when 'multi_enum'
              ids = value.is_a?(Array) ? value.map(&:to_i) : value.to_s.split(',').map(&:to_i)
              fv.where('NOT (value_ints && ?)', ids).pluck(:ticket_id).uniq
            when 'text', 'textarea'
              fv.where('value_text NOT LIKE ?', "%#{value}%").pluck(:ticket_id)
            end
          when TicketViewCondition::LESS_THAN
            t = (Time.zone.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num < ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt < ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::GREATER_THAN
            t = (Time.zone.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num > ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt > ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::GREATER_THAN_OR_EQUAL
            t = (Time.zone.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num >= ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt >= ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::LESS_THAN_OR_EQUAL
            t = (Time.zone.parse(value.to_s) rescue nil)
            case field_type
            when 'number' then fv.where('value_num <= ?', value.to_f).pluck(:ticket_id)
            when 'date', 'datetime' then t ? fv.where('value_dt <= ?', t).pluck(:ticket_id) : []
            end
          when TicketViewCondition::EQUAL
            case field_type
            when 'enum', 'relation' then fv.where(value_int: value.to_i).pluck(:ticket_id)
            when 'boolean' then fv.where(value_bool: ActiveModel::Type::Boolean.new.cast(value)).pluck(:ticket_id)
            when 'date', 'datetime'
              t = Time.zone.parse(value.to_s) rescue nil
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
              b = Time.zone.parse(parts[0].to_s) rescue nil
              a = Time.zone.parse(parts[1].to_s) rescue nil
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

    def field_value_join_sql(field_key, value_alias, join_type: 'LEFT JOIN')
      field_alias = "field_#{value_alias}"
      quoted_key = ActiveRecord::Base.connection.quote(field_key)

      <<~SQL.squish
        #{join_type} ticket_fields #{field_alias}
          ON #{field_alias}.ticket_field_set_id = tickets.field_set_id
         AND #{field_alias}.field_key = #{quoted_key}
        #{join_type} ticket_field_values #{value_alias}
          ON #{value_alias}.ticket_id = tickets.id
         AND #{value_alias}.field_id = #{field_alias}.id
      SQL
    end

    def no_field_value_exists_sql(field_key)
      quoted_key = ActiveRecord::Base.connection.quote(field_key)

      <<~SQL.squish
        NOT EXISTS (
          SELECT 1
          FROM ticket_fields f_missing
          INNER JOIN ticket_field_values fv_missing
            ON fv_missing.field_id = f_missing.id
           AND fv_missing.ticket_id = tickets.id
          WHERE f_missing.ticket_field_set_id = tickets.field_set_id
            AND f_missing.field_key = #{quoted_key}
        )
      SQL
    end
  end
end
