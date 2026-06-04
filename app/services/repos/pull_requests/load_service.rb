# frozen_string_literal: true

module Repos
  module PullRequests
    class LoadService < Service::RepoBase
      include TicketsHelper

      def call
        params.each do |k, v|
          params[k] = v.gsub(/'|"|`|;|\./, '') if v && v.is_a?(String)
        end

        params[:per] ||= 10
        params[:status] = tickets_filter[:open] if params[:status].blank?

        pull_requests = params[:author_id].blank? ? repo.pull_requests : repo.pull_requests.where(author_id: params[:author_id])
        pull_requests = pull_requests.where('title LIKE ?', "%#{params[:search]}%") if params[:search].present?

        pull_requests = case params[:status]
                        when tickets_filter[:closed] then pull_requests.closed
                        when tickets_filter[:open] then pull_requests.opened
                        when tickets_filter[:merged] then pull_requests.merged
                        else pull_requests
                        end

        pull_requests = pull_requests.filter_assigns(pull_requests, assignee: params[:assignee_id], tester: params[:tester_id], api_reviewer: params[:api_reviewer_id])

        pull_requests = pull_requests.cared(current_user) if params[:scope] == 'my-pulls'

        pull_requests = pull_requests.page(params[:page]).per(params[:per]) unless params[:count] == 'count'

        if params[:label_name].present?
          label_ids = repo.labels.where(name: params[:label_name]).pluck(:id)
          pull_requests = pull_requests.tagged_with_label_ids(label_ids)
        else
          pull_requests = pull_requests.includes(:labels) unless params[:count] == 'count'
        end
        pull_requests = pull_requests.tagged_with_label_ids(params[:label_ids]) if params[:label_ids].present?

        pull_requests = pull_requests.where(milestone_id: params[:milestone_id]) if params[:milestone_id].present?
        pull_requests = pull_requests.where(priority_id: params[:priority]) if params[:priority].present?
        pull_requests = case params[:sort]
                        when 'updated_at desc' then pull_requests.order('pull_requests.updated_at desc')
                        when 'closed_at desc' then pull_requests.order('pull_requests.closed_at desc')
                        when 'priority desc' then pull_requests.order('pull_requests.priority DESC, pull_requests.created_at desc')
                        when 'priority asc' then pull_requests.order('pull_requests.priority ASC, pull_requests.created_at desc')
                        else pull_requests.order('pull_requests.created_at desc')
                        end unless params[:count] == 'count'
        pull_requests = pull_requests.includes(:author, repo: [ :team ], assigns: [ :user ]) unless params[:count] == 'count'

        pull_requests
      end

      def group_of_state_count
        pull_requests = call
        counts = RepoPrStatistic.counts_by_pr_state(pull_requests)

        [ counts[:total_count], counts[:opened_count], counts[:merged_count], counts[:closed_count] ]
      end
    end
  end
end
