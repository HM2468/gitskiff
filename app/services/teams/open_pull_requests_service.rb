# frozen_string_literal: true

module Teams
  # Open pull requests of a team (team home "Open PRs" tab): the chip counts
  # (all / failed checks / stale / review pending) and the filtered, paginated
  # list, limited to the repos the member can read. Chip counts cover the whole
  # team; the repository and author filters narrow the list only.
  class OpenPullRequestsService < Service::TeamBase
    include Pageable

    CHIPS = %w[all failed_checks stale review_requested].freeze

    def call
      scope = DashboardService.new(current_user, team).open_pull_requests
      chip  = CHIPS.include?(params[:chip]) ? params[:chip] : 'all'
      success(payload: {
        pull_requests: chip_scope(scope, chip).where(filters)
                             .includes(:author, :labels, :reviewer_users, repo: :namespace)
                             .order(updated_at: :desc, id: :desc).page(page).per(per_page),
        chip:,
        chip_counts: CHIPS.index_with { |value| chip_scope(scope, value).count },
        filters:,
        repositories: Repo.where(id: scope.select(:repo_id)).order(:name, :path),
        authors: User.where(id: scope.select(:author_id)).order(:name, :username)
      })
    end

    private

    def filters
      @filters ||= { repo_id: params[:repo_id], author_id: params[:author_id] }.compact_blank
    end

    def chip_scope(scope, chip)
      case chip
      when 'failed_checks'    then scope.checks_failed
      when 'stale'            then scope.stale
      when 'review_requested' then scope.with_check_state(:check_pending)
      else scope
      end
    end
  end
end
