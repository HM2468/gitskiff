# frozen_string_literal: true

class PullRequest::ManageJob < ApplicationJob
  queue_as :pull_request
  sidekiq_options retry: 2

  def perform(action, pull_request_id, *args)
    pull_request = PullRequest.find_by(id: pull_request_id)
    return if pull_request.nil?
    send(action, pull_request, args.extract_options!.with_indifferent_access)
  end

  private

  def push(pull_request, options = {})
    return unless pull_request.source && pull_request.opened?

    pull_request.fetch_ref!
    ::Repos::PullRequests::ReloadDiffsService.new(pull_request, options[:pusher_id]).call(is_force_push: options[:is_force_push] || false, branch_type: options[:branch_type] || 'source_branch_changed')
  end

  def rm_ref(pull_request, options = {})
    pull_request.target_repo.repository.delete_refs(pull_request[:source_branch])
    PullRequest.close_with_branch_and_repo_id(
      pull_request[:source_branch],
      pull_request.target_repo.id,
      pull_request.author
    )
  end

  def resolve_conflicts(pull_request, options = {})
    return unless options.has_key?(:user_id)
    return unless options[:parameters].is_a?(Hash)
    ::Repos::PullRequests::Conflicts::ResolveService.new(
      User.find_by(id: options[:user_id]),
      pull_request,
      **options[:parameters].deep_symbolize_keys
    ).resolve_conflicts
  end
end
