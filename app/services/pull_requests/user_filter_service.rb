# frozen_string_literal: true

module PullRequests
  # The filters and sort of a user's pull request lists, across repositories
  class UserFilterService
    # A pull request list without a sort shows the open ones first, then the
    # merged, then the closed (the rank the state column carries by name).
    STATE_SORT_SQL = <<~SQL.squish
      CASE "pull_requests"."state"
        WHEN 'opened' THEN 1
        WHEN 'merged' THEN 2
        ELSE 3
      END
    SQL

    attr_accessor :items, :params, :total_count, :open_count,
                  :merged_count, :close_count, :need_count

    def initialize(items, params, current_user = nil, user_group_list_role: nil)
      @items = items
      @params = params
      @current_user = current_user
      @user_group_list_role = user_group_list_role
    end

    def call
      apply_filter(items)
    end

    def apply_filter(items)
      items = items.where(repo_id: params[:repo_id]) if params[:repo_id].present?
      items = items.where(team_id: params[:team_id]) if params[:team_id].present?
      items = items.search(params[:search]) if params[:search].present?
      items = items.where(author_id: params[:author_id]) if params[:author_id].present?

      pull_request_filter(items)
    end

    def pull_requests_sort(pull_requests, condition)
      pulls = if condition.blank?
                pull_requests.except(:order).order(Arel.sql("#{STATE_SORT_SQL} asc, pull_requests.created_at desc"))
              else
                condition = [ 'created_at desc', 'created_at', 'created_at asc', 'closed_at asc', 'closed_at desc',
                             'closed_at', 'merged_at desc', 'merged_at asc', 'updated_at desc', 'updated_at asc'
                            ].include?(condition) ? condition : 'created_at desc'
                condition = condition.sub('merged_at', 'closed_at')
                pull_requests.except(:order).order("pull_requests.#{condition}")
              end
      pulls
    end

    private

    def pull_request_filter(pull_requests)
      if params[:reviewer_id].present?
        pull_requests = pull_requests.filter_by_reviewer(pull_requests, reviewer_id: params[:reviewer_id])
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

      if need_count
        counts = PullRequest.counts_by_state(pull_requests)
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
  end
end
