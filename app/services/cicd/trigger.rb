# frozen_string_literal: true

module Cicd
  # Turns a published event into check runs of the repository's matching jobs
  # (docs/cicd_design.md 7.1). Only enabled jobs of enabled team integrations
  # on team repositories qualify (RepositoryAccess.bindings).
  #
  # Every event requests only the checks still unsettled on the commit
  # (CheckResults.unsettled_keys): a new commit runs all of them, a reopened
  # pull request fills in what did not pass, and a repeated event for the
  # same commit (reopen also reloads the diff; a manual refresh) runs nothing.
  class Trigger
    PULL_REQUEST_EVENTS = {
      'pull_request.created' => 'created', 'pull_request.push_code' => 'push_code', 'pull_request.reopened' => 'reopened'
    }.freeze
    PUSH_EVENT = 'repo.push_code'

    Context = Data.define(:kind, :reason, :repo, :pull_request, :head_sha, :base_sha, :ref, :branch, :sender)

    def self.call(event) = new(event).call

    def initialize(event)
      @event = event
    end

    # The main runs this event created; empty when every check of every
    # matching job is already running or passed on the commit
    def call
      context = pull_request_context || push_context
      return [] unless context && CicdRecordValidations::SHA_PATTERN.match?(context.head_sha.to_s)

      jobs(context).filter_map do |job|
        RunCreator.call(job:, checks: CheckResults.unsettled_keys(job, context.head_sha), head_sha: context.head_sha,
                        base_sha: context.base_sha, ref: context.ref, pull_request: context.pull_request,
                        triggered_by: context.sender, source: "event:#{@event.id}", trigger_event: context.kind,
                        trigger_reason: context.reason)
      end
    end

    # No filters: every branch. "*" also matches "/" (release/* matches release/1/2)
    def self.branch_matches?(filters, branch)
      filters = Array(filters)
      filters.empty? || filters.any? { |filter| File.fnmatch?(filter, branch) }
    end

    private

    def sender = @event.actor.is_a?(User) ? @event.actor : nil

    def pull_request_context
      reason = PULL_REQUEST_EVENTS[@event.event_key] or return
      pull_request = @event.subject
      return unless pull_request.is_a?(PullRequest) && pull_request.opened?

      Context.new(kind: 'pull_request', reason:, repo: pull_request.repo, pull_request:,
                  head_sha: @event.metadata['head_sha'].presence || pull_request.head_sha,
                  base_sha: pull_request.target_branch_sha, ref: "refs/heads/#{pull_request.source_branch}",
                  branch: pull_request.target_branch, sender:)
    end

    # Branch pushes only; deleting a branch triggers nothing
    def push_context
      return unless @event.event_key == PUSH_EVENT

      push = @event.subject
      return unless push.is_a?(Event) && push.push? && push.branch? && !push.rm_ref? && push.repo

      Context.new(kind: 'push', reason: 'push', repo: push.repo, pull_request: nil, head_sha: push.commit_to,
                  base_sha: nil, ref: "refs/heads/#{push.branch_name}", branch: push.branch_name, sender:)
    end

    def jobs(context)
      RepositoryAccess.bindings(context.repo).includes(:integration, :repo).order(:id).select do |job|
        Array(job.events).include?(context.kind) && self.class.branch_matches?(job.branch_filters, context.branch) &&
          !(context.kind == 'push' && covered_by_pull_request?(job, context))
      end
    end

    # A push to a branch with an open pull request also reloads that pull
    # request's diff, which triggers the job through pull_request.push_code
    def covered_by_pull_request?(job, context)
      Array(job.events).include?('pull_request') &&
        context.repo.pull_requests.opened.where(source_branch: context.branch).exists?
    end
  end
end
