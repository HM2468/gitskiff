module PullRequests
  class ListService
    include PunditCan
    include PullRequestsHelper
    attr_reader :current_user, :params

    class ListServiceError < StandardError; end

    class ListFilter
      attr_accessor :total_count, :open_count, :merged_count, :close_count

      def initialize(user, pull_requests, opts = {}, target = nil)
      @user          = user
      @pull_requests = pull_requests
      @target        = target
      raw = if opts.is_a?(ActionController::Parameters)
        opts.to_unsafe_h
            else
        opts
            end
      @opts = raw.to_h.symbolize_keys
      @total_count, @open_count, @merged_count, @close_count = 0, 0, 0, 0
      @params_can_cached = false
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
          group.pull_request_state_count_with_cache(@pull_requests, @params_can_cached).tap do |group_count_hash|
            @total_count  = group_count_hash.values.sum.to_i
            @open_count   = group_count_hash['opened'].to_i
            @merged_count = group_count_hash['merged'].to_i
            @close_count  = @total_count - @merged_count - @open_count
          end
        end
        self
      end

      def filter_by_repo_type
        update_result do
          if @opts[:repo_type].present?
            type = @opts[:repo_type].to_s == '0' ? [ 0, 2 ] : 1
            @params_can_cached = (type == 1) # only cached public
            @pull_requests.joins(:repo).where(repos: { public: type })
          end
        end
      end

      def filter_by_repo
        update_result do
          if @opts[:repo_id].present? || @opts[:target_repo].present?
            @params_can_cached = false
            @pull_requests.where(repo_id: @opts[:repo_id].presence || @opts[:target_repo].presence)
          end
        end
      end

      def filter_by_team
        update_result { @pull_requests.where(team_id: @opts[:team_id]) if @opts[:team_id].present? }
      end

      def filter_by_search
        update_result do
          if @opts[:search].present?
            @params_can_cached = false
            @pull_requests.search(@opts[:search])
          end
        end
      end

      def filter_by_author
        update_result do
          if @opts[:author_id].present?
            @params_can_cached = false
            @pull_requests.where(author_id: @opts[:author_id])
          end
        end
      end

      def filter_by_ticket
        ticket = if @opts[:ticket_id].present?
                  Ticket.find_by_id(@opts[:ticket_id])
                 elsif @opts[:ticket_number].present? || @opts[:ticket_ident].present?
                  Ticket.find_by_ident(@opts[:ticket_number] || @opts[:ticket_ident])
                 end

        update_result do
          if ticket.present?
            @pull_requests.where(id: ticket.pull_requests.pluck(:id))
          else
            @pull_requests
          end
        end
      end

      def filter_by_assigns
        update_result do
          @pull_requests.filter_assigns(
            @pull_requests,
            assignee: @opts[:assignee_id],
            tester: @opts[:tester_id],
            api_reviewer: @opts[:api_reviewer_id]
          )
        end
      end

      def filter_by_milestone
        update_result do
          if @opts[:milestone_id].present?
            @pull_requests.where(milestone_id: @opts[:milestone_id])
          end
        end
      end

      def filter_by_state
        update_result do
          case @opts[:state]
          when 'open'
            @pull_requests.opened
          when 'closed'
            @pull_requests.closed
          when 'merged'
            @pull_requests.merged
          else
            @pull_requests
          end
        end
      end

      def filter_by_state_for_group
        update_result do
          case @opts[:status] || @opts[:state]
          when 'closed'
            @pull_requests.closed
          when 'all'
            @pull_requests
          when 'merged'
            @pull_requests.merged
          else
            @pull_requests.opened
          end
        end
      end

      def filter_by_labels_for_group
        update_result do
          if @opts[:single_label_text].present? || @opts[:single_label_id].present?
            @params_can_cached = false
            label_ids = []
            label_ids << @opts[:single_label_id].to_i if @opts[:single_label_id].present?
            @pull_requests.tagged_with_label_ids(label_ids.uniq)
          end
        end

        update_result do
          if @opts[:label_text].present? || @opts[:label_ids].present?
            @params_can_cached = false
            label_ids = []
            label_ids += @opts[:label_ids].split(',') if @opts[:label_ids].present?
            @pull_requests.tagged_with_label_ids(label_ids.uniq)
          end
        end
      end

      def filter_by_source_repo
        update_result do
          if @opts[:source_repo_namespace].present? && @opts[:source_repo_namespace].to_s.downcase != @target.namespace.path
            source = Repo.find_with_namespace("#{@opts[:source_repo_namespace]}/#{@target&.path}")
            @pull_requests.where(source_repo: source&.id) if source
          end
        end
      end

      def filter_by_labels
        update_result do
          if @opts[:label_names].present? || @opts[:labels].present?
            @pull_requests.tagged_with_labels(@opts[:label_names] || @opts[:labels])
          else
            @pull_requests.includes(:labels)
          end
        end
      end

      def filter_by_scope
        update_result do
          if @opts[:scope] == 'my-pulls'
            @params_can_cached = false
            @pull_requests.cared(@user)
          end
        end
      end

      def filter_by_priority
        update_result { @pull_requests.where(priority: @opts[:priority]) if @opts[:priority].present? }
      end

      def filter_by_source_branch
        update_result do
          if @opts[:source_branch].present?
            @pull_requests.where(source_branch: @opts[:source_branch])
          end
        end
      end

      def filter_by_target_branch
        update_result do
          if @opts[:target_branch].present?
            @pull_requests.where(target_branch: @opts[:target_branch])
          end
        end
      end

      def result(need_count: false)
        total_num, open_num, merged_num, close_num = @total_count, @open_count, @merged_count, @close_count
        if need_count
          @pull_requests.define_singleton_method(:total_num) { total_num }
          @pull_requests.define_singleton_method(:open_num) { open_num }
          @pull_requests.define_singleton_method(:merged_num) { merged_num }
          @pull_requests.define_singleton_method(:close_num) { close_num }
        end
        @pull_requests
      end

      def sort_result
        sort, direction = @opts[:sort], @opts[:direction]
        direction = [ 'desc', 'asc' ].include?(direction) ? direction : 'asc'
        update_result do
          case sort
          when 'created'
            @pull_requests.order("created_at #{direction}")
          when 'updated'
            @pull_requests.order("updated_at #{direction}")
          when 'popularity'
            @pull_requests.joins('left join notes on notes.noteable_id = pull_requests.id')
              .group('pull_requests.id')
              .select('pull_requests.*, count(*) as comment_count')
              .order('comment_count desc')
          when 'long-running'
            last_month = Time.now - 1.month
            @pull_requests.where('updated_at > ?', last_month).order("updated_at #{direction}")
          else
            @pull_requests
          end
        end
      end

      def group_sort(simple: false)
        update_result do
          condition = @opts[:sort]
          if condition.blank?
            @pull_requests.except(:order).order('pull_requests.state_int desc, pull_requests.created_at desc')
          else
            conditions = if simple
                           [ 'created_at desc', 'created_at', 'created_at asc', 'closed_at asc', 'closed_at desc', 'closed_at' ]
                         else
                           [ 'created_at desc', 'created_at', 'created_at asc', 'closed_at asc', 'closed_at desc',
                            'closed_at', 'priority desc', 'priority asc', 'priority', 'merged_at desc', 'merged_at asc' ]
                         end
            condition = conditions.include?(condition) ? condition : 'created_at desc'
            condition = condition.sub('merged_at', 'closed_at')
            @pull_requests.except(:order).order("pull_requests.#{condition}")
          end
        end
      end

      def simple_sort_result
        sort, direction = @opts[:sort], @opts[:direction]
        direction = [ 'desc', 'asc' ].include?(direction) ? direction : 'asc'
        update_result do
          case sort
          when 'created'
            @pull_requests.order("created_at #{direction}")
          when 'updated'
            @pull_requests.order("updated_at #{direction}")
          else
            @pull_requests
          end
        end
      end

      private
      def update_result
        new_result = yield
        @pull_requests = new_result unless new_result.nil?
        self
      end
    end

    def initialize(user, params = {})
      @current_user = user
      @params = params
    end

    # Returns { prs:, open_count:, merged_count:, closed_count: }.
    # Pass repo: nil for the cross-repo dashboard view.
    def call(repo: nil)
      base_filter = if repo
                      repo_pull_requests(repo)
                    else
                      dashboard_pull_requests
                    end

      filter = ListFilter.new(current_user, base_filter, params)
                 .refresh_count

      open_count   = filter.open_count
      merged_count = filter.merged_count
      closed_count = filter.close_count

      prs = ListFilter.new(current_user, filter.result, params)
              .filter_by_state_for_group
              .group_sort
              .result

      { prs:, open_count:, merged_count:, closed_count: }
    end

    def dashboard_pull_requests
      current_user.cared_pull_requests.not_internal_repo
        .then { |prs| ListFilter.new(current_user, prs, params)
                        .filter_by_author
                        .filter_by_assigns
                        .filter_by_milestone
                        .filter_by_labels_for_group
                        .filter_by_search
                        .result }
    end

    def team_pull_requests(team)
      pull_requests = TeamPolicy::Scope.new(current_user, team).resolve_pull_requests

      ListFilter.new(current_user, pull_requests, params, team)
        .filter_by_ticket
        .filter_by_milestone
        .filter_by_state
        .filter_by_labels
        .filter_by_source_repo
        .filter_by_source_branch
        .filter_by_target_branch
        .sort_result
        .result
    end

    def sort_pull_requests(pull_requests, team)
      ListFilter.new(current_user, pull_requests, params, team).sort_result.result
    end

    def repo_pull_requests(repo)
      pull_requests = if can?(current_user, :read_pull_request, repo)
                        repo.pull_requests
                      else
                        ::PullRequest.none
                      end

      ListFilter.new(current_user, pull_requests, params, repo)
        .filter_by_author
        .filter_by_assigns
        .filter_by_milestone
        .filter_by_labels_for_group
        .filter_by_source_branch
        .filter_by_target_branch
        .filter_by_search
        .result
    end
  end
end
