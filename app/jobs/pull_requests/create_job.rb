# frozen_string_literal: true

class PullRequests::CreateJob < ApplicationJob
  queue_as :create_pull_request
  sidekiq_options retry: 3

  def perform(pull_request_id)
    return unless pull_request = PullRequest.find_by(id: pull_request_id)

    pull_request.fetch_ref!
    pull_request.reload_code
    pull_request.delete_auto_create_key
    EventBus.publish('pull_request.created', actor: pull_request.author, subject: pull_request, team: pull_request.team,
                                              metadata: { head_sha: pull_request.head_sha })
  end
end
