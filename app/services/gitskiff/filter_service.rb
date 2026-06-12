# frozen_string_literal: true

module Gitskiff
  class FilterService
    attr_accessor :items, :params, :total_count, :open_count,
                  :merged_count, :close_count, :need_count

    def initialize(items, params, type, current_user = nil, team = nil, user_group_list_role: nil)
      @items = items
      @params = params
      @type = type
      @current_user = current_user
      @team = team
      @user_group_list_role = user_group_list_role
    end

    def call
      apply_filter(items, @type)
    end

    def apply_filter(items, type)
      items = items.where(repo_id: params[:repo_id]) if params[:repo_id].present?
      items = items.where(team_id: params[:team_id]) if params[:team_id].present?
      items = items.search(params[:search]) if params[:search].present?
      items = items.where(author_id: params[:author_id]) if params[:author_id].present?

      if type == 'ticket'
        tickets_filter(items)
      elsif type == 'pull_request'
        pull_request_filter(items)
      end
    end

    def pull_requests_sort(pull_requests, condition, is_all_tag_merged_at = '')
      pulls = if condition.blank?
                pull_requests.except(:order).order('pull_requests.state_int desc, pull_requests.created_at desc')
              elsif is_all_tag_merged_at == 'all' && [ 'merged_at desc', 'merged_at asc' ].include?(condition)
                sort = condition.split(' ')[1] rescue 'desc'
                condition = "(state_int = #{PullRequest::STATE_INT[:merged]}) desc, created_at #{sort}"
                pull_requests.except(:order).order(condition)
              else
                condition = [ 'created_at desc', 'created_at', 'created_at asc', 'closed_at asc', 'closed_at desc',
                             'closed_at', 'priority desc', 'priority asc', 'priority', 'merged_at desc', 'merged_at asc', 'updated_at desc', 'updated_at asc'
                            ].include?(condition) ? condition : 'created_at desc'
                condition = condition.sub('merged_at', 'closed_at')
                pull_requests.except(:order).order("pull_requests.#{condition}")
              end
      if pull_requests.respond_to?(:cached_count)
        pulls.define_singleton_method(:cached_count) { pull_requests.cached_count }
      end
      pulls
    end

    private

    def tickets_filter(tickets)
      if params[:scope] == 'my-tickets' && @current_user
        my_ticket_ids = tickets.my_ticket_ids(@current_user)
        tickets = tickets.where(id: my_ticket_ids)
      end

      if params[:top_level].present? && Ticket::ALL_TOP_LEVELS.include?(params[:top_level].to_i)
        tickets = tickets.where(top_level: params[:top_level])
      end

      assignee_ids = params[:assignee_ids].presence || params[:assignee_id]
      tickets = tickets.where(assignee_id: assignee_ids) if assignee_ids.present?

      tickets = tickets.where(priority_id: params[:priority]) if params[:priority].present?
      tickets = tickets.tagged_with_labels(params[:labels]) if params[:labels].present?

      if params[:collaborator_ids].present?
        tickets = tickets.joins(:ticket_collaborators).where('"ticket_collaborators".user_id IN (?)', params[:collaborator_ids])
      end

      tickets = date_filter(tickets, 'created_at')
      tickets = date_filter(tickets, 'plan_started_at')
      tickets = date_filter(tickets, 'deadline')

      tickets = tickets.where(type_id: params[:ticket_type_id]) if params[:ticket_type_id].present? && params[:ticket_type_id] != 'all'
      ticket_state_ids = params[:ticket_state_ids] || params[:ticket_state_id]
      tickets = tickets.where(state_id: ticket_state_ids) if ticket_state_ids.present? && ticket_state_ids != 'all'
      if params[:state].present? && params[:state] != 'all'
        state_int_val = Ticket::STATE_INT[params[:state].to_s]
        tickets = tickets.where(state_id: state_int_val) if state_int_val
      end

      tickets = case params[:deadline_type]
                when 'today'
                 tickets.where('"tickets".deadline >= ? and "tickets".deadline < ?', Time.now, Date.today.next_day)
                when 'week'
                 tickets.where('"tickets".deadline >= ? and "tickets".deadline < ?', Time.now, Date.today.next_week)
                when 'month'
                 tickets.where('"tickets".deadline >= ? and "tickets".deadline < ?', Time.now, Date.today.at_beginning_of_month.next_month)
                when 'expired'
                 tickets.where('"tickets".deadline < ? and ("tickets".finished_at is null OR "tickets".finished_at > "tickets".deadline)', Time.now)
                when 'not_expired'
                 tickets.where('"tickets".deadline > ?', Time.now)
                when 'none'
                 tickets.where(deadline: nil)
                else
                 tickets
                end

      tickets = tickets.where(parent_id: 0) if params[:filter_child].present?

      tickets = tickets.where(parent_id: params[:parent_id]) if params[:parent_id].present?

      tickets = tickets.fuzzy_search(params[:search]) if params[:search].present?

      tickets = tickets.where(root_id: params[:root_id]) if params[:root_id].present?

      ticket_sort(tickets, params[:sort])
    end

    def pull_request_filter(pull_requests)
      if params.values_at('assignee_id', 'tester_id', 'api_reviewer_id').any?(&:present?)
        pull_requests = pull_requests.filter_assigns(
          pull_requests,
          assignee: params[:assignee_id],
          tester: params[:tester_id],
          api_reviewer: params[:api_reviewer_id]
        )
      end

      pull_requests = pull_requests.cared(@current_user) if params[:scope] == 'my-pulls'

      single_label_name = params[:single_label_text].presence
      if single_label_name
        label_ids = []
        label_ids += params[:single_label_id] if params[:single_label_id].present?
        pull_requests = pull_requests.tagged_with_label_ids(label_ids.uniq)
      end

      if params[:label_text].present? || params[:label_ids].present?
        label_ids = []
        label_ids += params[:label_ids].split(',') if params[:label_ids].present?
        pull_requests = pull_requests.tagged_with_label_ids(label_ids.uniq)
      end

      pull_requests = pull_requests.where(priority: params[:priority]) if params[:priority].present?

      if need_count
        counts = RepoPrStatistic.counts_by_pr_state(pull_requests)
        @total_count  = counts[:total_count]
        @open_count   = counts[:opened_count]
        @merged_count = counts[:merged_count]
        @close_count  = counts[:closed_count]
      end

      state = params[:status] || params[:state]
      pull_requests = case state
                      when 'closed'
                        pull_requests.closed
                      when 'all'
                        pull_requests
                      when 'merged'
                        pull_requests.merged
                      else
                        pull_requests.opened
                      end

      sort_condition = case @user_group_list_role
                       when :visitor, :anonym
                         params[:sort].blank? ? 'created_at desc' : params[:sort]
                       else
                         params[:sort]
                       end
      pull_requests_sort(pull_requests, sort_condition)
    end

    def ticket_sort(tickets, condition)
      sort_key, sort_way = (condition || '').split(' ')
      sort_way = sort_way.in?(%w[desc asc DESC ASC]) ? sort_way : 'DESC'

      if sort_key.in?(%w[created_at updated_at])
        condition = "\"tickets\".#{sort_key} #{sort_way}, \"tickets\".id #{sort_way}"
      elsif sort_key == 'gantt_tree'
        condition = '"tickets".parent_id ASC, "tickets".sort DESC'
      elsif sort_key.present? && sort_key.in?(Ticket.column_names)
        condition = "case \"tickets\".state_id WHEN #{Ticket::STATE_INT[Ticket::OPEN_STATE]} THEN 1 WHEN #{Ticket::STATE_INT[Ticket::PROGRESSING_STATE]} THEN 1 WHEN #{Ticket::STATE_INT[Ticket::CLOSED_STATE]} THEN 2 WHEN #{Ticket::STATE_INT[Ticket::REJECTED_STATE]} THEN 3 ELSE 4 END, \"tickets\".#{sort_key} #{sort_way}, \"tickets\".id DESC"
      else
        condition = "case \"tickets\".state_id WHEN #{Ticket::STATE_INT[Ticket::OPEN_STATE]} THEN 1 WHEN #{Ticket::STATE_INT[Ticket::PROGRESSING_STATE]} THEN 1 WHEN #{Ticket::STATE_INT[Ticket::CLOSED_STATE]} THEN 2 WHEN #{Ticket::STATE_INT[Ticket::REJECTED_STATE]} THEN 3 ELSE 4 END, \"tickets\".priority DESC, \"tickets\".id DESC"
      end

      tickets.except(:order).order(condition)
    end

    def date_filter(tickets, field)
      start_time = params["#{field}_start"]
      end_time = params["#{field}_end"]
      return tickets if start_time.blank? || end_time.blank?
      tickets.where("\"tickets\".#{field} >= ? and \"tickets\".#{field} <= ?", start_time, Date.parse(end_time).end_of_day) rescue tickets
    end
  end
end
