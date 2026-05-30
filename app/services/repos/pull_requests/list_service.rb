# frozen_string_literal: true

module Repos
  module PullRequests
    # Cross-repo pull request list with filtering, count aggregation, and pagination.
    #
    # Used on the global PR dashboard (current user's PRs across all repos).
    # For repo-scoped PR lists, use FilterService instead.
    #
    # Usage:
    #   service = Repos::PullRequests::ListService.new(current_user, params)
    #   prs     = service.call(repo: repo).distinct.page(1).per(20)
    class ListService
      include PunditCan
      include PullRequestsHelper

      attr_reader :current_user, :params

      def initialize(current_user, params)
        @current_user = current_user
        @params       = params
      end

      def call(repo: nil)
        scope = PullRequest.all
        scope = ListFilter.new(current_user, scope, params).apply
        scope = scope.where(repo_id: repo.id) if repo
        scope
      end

      # ---------- ListFilter (inner class) ----------

      class ListFilter
        attr_accessor :total_count, :open_count, :merged_count, :close_count

        def initialize(user, pull_requests, opts = {}, target = nil)
          @user          = user
          @pull_requests = pull_requests
          @target        = target
          @opts          = opts.is_a?(ActionController::Parameters) ? opts.to_unsafe_h.symbolize_keys : opts.to_h.symbolize_keys
          @total_count = @open_count = @merged_count = @close_count = 0
          @params_can_cached = false
        end

        def apply
          result = @pull_requests
          result = apply_repo_type(result)
          result = apply_repo(result)
          result = apply_team(result)
          result = apply_search(result)
          result = apply_state(result)
          result = apply_label(result)
          result = apply_author(result)
          result = apply_assignee(result)
          result = apply_mention(result)
          result = apply_tester(result)
          result = apply_milestone(result)
          result = apply_sort(result)
          result
        end

        def refresh_count(need_count: true)
          if need_count
            counts = RepoPrStatistic.counts_by_pr_state(@pull_requests)
            @total_count  = counts[:total_count]
            @open_count   = counts[:opened_count]
            @merged_count = counts[:merged_count]
            @close_count  = counts[:closed_count]
          end
          self
        end

        def refresh_count_with_group_cache(need_count: true, group: nil)
          if need_count && group.present?
            group.pull_request_state_count_with_cache(@pull_requests, @params_can_cached).tap do |h|
              @total_count  = h.values.sum.to_i
              @open_count   = h['opened'].to_i
              @merged_count = h['merged'].to_i
              @close_count  = @total_count - @merged_count - @open_count
            end
          end
          self
        end

        # Individual filter methods kept public for partial application by callers.
        def filter_by_repo_type  = update_result { apply_repo_type(@pull_requests) }
        def filter_by_repo       = update_result { apply_repo(@pull_requests) }
        def filter_by_team       = update_result { apply_team(@pull_requests) }
        def filter_by_search     = update_result { apply_search(@pull_requests) }
        def filter_by_state      = update_result { apply_state(@pull_requests) }
        def filter_by_label      = update_result { apply_label(@pull_requests) }
        def filter_by_author     = update_result { apply_author(@pull_requests) }
        def filter_by_assignee   = update_result { apply_assignee(@pull_requests) }
        def filter_by_mention    = update_result { apply_mention(@pull_requests) }
        def filter_by_tester     = update_result { apply_tester(@pull_requests) }
        def filter_by_milestone  = update_result { apply_milestone(@pull_requests) }
        def filter_by_sort       = update_result { apply_sort(@pull_requests) }

        private

        def update_result
          @pull_requests = yield || @pull_requests
          self
        end

        def apply_repo_type(scope)
          return scope unless @opts[:repo_type].present?

          type = @opts[:repo_type].to_s == '0' ? [ 0, 2 ] : 1
          @params_can_cached = (type == 1)
          scope.joins(:repo).where(repos: { public: type })
        end

        def apply_repo(scope)
          id = @opts[:repo_id].presence || @opts[:target_repo].presence
          return scope unless id.present?

          @params_can_cached = false
          scope.where(repo_id: id)
        end

        def apply_team(scope)
          @opts[:team_id].present? ? scope.where(team_id: @opts[:team_id]) : scope
        end

        def apply_search(scope)
          return scope unless @opts[:search].present?

          @params_can_cached = false
          scope.search(@opts[:search])
        end

        def apply_state(scope)
          case @opts[:state]&.to_s
          when 'open'   then scope.opened
          when 'closed' then scope.closed
          when 'merged' then scope.merged
          else scope
          end
        end

        def apply_label(scope)
          @opts[:label_name].present? ? scope.tagged_with_label(@opts[:label_name]) : scope
        end

        def apply_author(scope)
          return scope unless @opts[:author_id].present?

          @params_can_cached = false
          scope.where(author_id: @opts[:author_id])
        end

        def apply_assignee(scope)
          return scope unless @opts[:assignee_id].present?

          @params_can_cached = false
          scope.assigned_to(@opts[:assignee_id])
        end

        def apply_mention(scope)
          return scope unless @opts[:mentioned_id].present?

          @params_can_cached = false
          scope.mentioned_by(@opts[:mentioned_id])
        end

        def apply_tester(scope)
          return scope unless @opts[:tester_id].present?

          @params_can_cached = false
          scope.tested_by(@opts[:tester_id])
        end

        def apply_milestone(scope)
          @opts[:milestone_id].present? ? scope.where(milestone_id: @opts[:milestone_id]) : scope
        end

        def apply_sort(scope)
          direction = %w[desc asc].include?(@opts[:sort_direction]) ? @opts[:sort_direction] : 'desc'
          case @opts[:sort]
          when 'latest_updated'
            scope.order("pull_requests.updated_at #{direction}")
          when 'oldest_created'
            scope.order('pull_requests.id asc')
          else
            scope.order("pull_requests.id #{direction}")
          end
        end
      end
    end
  end
end
