# frozen_string_literal: true

module Repos
  module Branches
    # Lists repository branches with filtering, sorting, and pagination.
    #
    # Branches come from two sources:
    #   - Git (Gitaly): live branch data for active/stale scopes
    #   - SQL (Branch model): for deleted and created_by_me scopes
    #
    # When the SQL and Git counts diverge, a background sync is triggered.
    #
    # Usage:
    #   result = Repos::Branches::ListService.new(repo, current_user).call(
    #     scope:            'all',        # all | active | stale | deleted | created_by_me
    #     page:             1,
    #     per_page:         20,
    #     sort:             'updated_desc',
    #     search:           'feature',
    #     creator_id:       42,
    #     need_scope_count: true
    #   )
    #   result.payload[:branches]
    #   result.payload[:scope_count]
    #   result.payload[:total_count]
    class ListService < Service::RepoBase
      ALL_SCOPES       = %w[deleted created_by_me stale active all].freeze
      SQL_SCOPES       = %w[deleted created_by_me].freeze

      def call(query = {})
        @query = query.with_indifferent_access
        @query[:scope] ||= 'all'

        trigger_sync_if_needed

        scope_count = if @query[:need_scope_count].present?
                        count_all_scopes
                      else
                        count_scope(@query[:scope])
                      end

        branches    = fetch(@query[:scope], paginate: true, to_raw: true)
        total_count = scope_count["#{@query[:scope]}_count".to_sym]

        success(payload: { scope_count:, branches:, total_count: })
      end

      private

      def count_all_scopes
        ALL_SCOPES.each_with_object({}) do |sc, map|
          map["#{sc}_count".to_sym] = fetch(sc).count
        end
      end

      def count_scope(scope)
        { "#{scope}_count".to_sym => fetch(scope).count }
      end

      def fetch(scope, paginate: false, to_raw: false)
        page     = [ @query[:page].to_i, DEFAULT_PAGE ].max
        per_page = clamp_per_page(@query[:per_page])

        if SQL_SCOPES.include?(scope) || @query[:creator_id].present?
          branches = sql_fetch(scope)
          branches = branches.page(page).per(per_page) if paginate
          branches = sql_to_raw(branches) if to_raw
          branches
        else
          branches = git_fetch(scope)
          branches = Kaminari.paginate_array(branches).page(page).per(per_page) if paginate
          branches
        end
      end

      def git_fetch(scope)
        all    = cached_all_git_branches
        by_state = cached_branches_by_state

        scope == 'all' ? with_default_first(all) : (by_state[scope.to_sym] || [])
      end

      def sql_fetch(scope)
        branches = repo.branches
        branches = branches.where(user_id: current_user.id) if scope == 'created_by_me'

        # If counts are out of sync and creator filter is active, skip (data may be stale).
        return branches.none if counts_diverge? && @query[:creator_id].present?

        branches = branches.where('"branches"."name" LIKE ?', "%#{@query[:search]}%") if @query[:search].present?
        branches = branches.where(user_id: @query[:creator_id]) if @query[:creator_id].present?
        branches = scope == 'deleted' ? branches.only_deleted : branches.without_deleted

        sort_key, sort_dir = parse_sort
        branches.order("#{sort_key} #{sort_dir}")
      end

      def parse_sort
        key_map     = { 'updated' => 'updated_at', 'name' => 'name' }
        raw_key, raw_dir = @query[:sort].to_s.split('_')
        key = key_map[raw_key] || (@query[:scope] == 'deleted' ? 'deleted_at' : 'updated_at')
        dir = %w[asc desc].include?(raw_dir) ? raw_dir : 'desc'
        [ key, dir ]
      end

      # Ensure default branch appears first in the list.
      def with_default_first(branches)
        return branches if branches.first&.name == repo.default_branch

        defaults, rest = branches.partition { |b| b.name == repo.default_branch }
        defaults.any? ? defaults + rest : branches
      end

      def sql_to_raw(branches)
        oids       = branches.map(&:commit_sha).uniq
        commit_map = repo.repository.commits_by(oids:).index_by { |c| c.raw.id }

        branches.filter_map do |branch|
          commit = commit_map[branch.commit_sha]
          next if commit.blank?

          GitObject::Branch.new(repo.repository, branch.name, branch.commit_sha, commit.raw)
        end
      end

      def trigger_sync_if_needed
        return unless counts_diverge?

        Gitskiff::AppLogger.info(
          "#{self.class.name}: count mismatch on repo #{repo.id} " \
          "(sql=#{sql_branch_count}, git=#{git_branch_count})"
        )
        Branch::SyncJob.perform_later(repo.id) unless Rails.cache.read(CacheKey.branch_sync_lock(repo.id))
      end

      def counts_diverge?
        sql_branch_count != git_branch_count
      end

      def sql_branch_count
        @sql_branch_count ||= repo.branches.without_deleted.count
      end

      def git_branch_count
        # The app-level branch_names is Rails.cache-backed and invalidated on
        # pushes and branch changes, so the hot branch list path avoids a
        # per-request counting RPC.
        @git_branch_count ||= repo.repository.branch_names.size
      end

      def cached_all_git_branches
        @cached_all_git_branches ||=
          Gitskiff::BranchesQueryService.new(repo.repository, sort: @query[:sort], search: @query[:search]).execute
      end

      def cached_branches_by_state
        @cached_branches_by_state ||= cached_all_git_branches.group_by(&:state)
      end
    end
  end
end
