# frozen_string_literal: true

module Users
  # Pull requests a user created or is asked to review, across every repo they
  # can still read — the user home pull requests page and
  # GET /api/v2/user/pull_requests. Returns the filtered relation (unpaginated).
  class PullRequestsService < Service::Base
    SCOPES      = %w[created-by-me review-by-me].freeze
    STATUSES    = %w[open merged closed all].freeze
    FILTER_KEYS = %i[search sort repo_id].freeze

    # { open:, merged:, closed: } before the status filter; set by call(with_counts: true)
    attr_reader :counts

    def initialize(current_user, params = {})
      @current_user = current_user
      @params = params
    end

    def scope  = params[:scope].presence || SCOPES.first
    def status = params[:status].presence || 'open'

    def valid_scope?  = SCOPES.include?(scope)
    def valid_status? = STATUSES.include?(status)

    # namespace: optional Namespace — keeps PRs of repos it owns
    def call(with_counts: false, namespace: nil)
      @namespace = namespace
      pull_requests = PullRequest.readable_by(current_user)
      pull_requests = scope == 'review-by-me' ? pull_requests.review_by(current_user) : pull_requests.authored(current_user)
      pull_requests = pull_requests.where(repos: { public: params[:repo_type] }) if params[:repo_type].present?
      pull_requests = pull_requests.where(repo_id: Repo.in_namespace(@namespace).select(:id)) if @namespace

      filter = Gitskiff::FilterService.new(pull_requests, params.slice(*FILTER_KEYS).merge(status:), 'pull_request')
      filter.need_count = with_counts
      pull_requests = filter.call.distinct
      if with_counts
        @counts = { open: filter.open_count.to_i, merged: filter.merged_count.to_i, closed: filter.close_count.to_i }
      end
      pull_requests
    end
  end
end
