# frozen_string_literal: true

class PullRequests::UpdateJob < ApplicationJob
  queue_as :update_pull_requests
  sidekiq_options retry: 3

  def perform(repo_id, user_id, oldrev, newrev, ref, force_push = nil)
    return unless repo = Repo.find_by(id: repo_id)
    return unless user = User.find_by(id: user_id)

    PullRequests::RefreshService.new(repo, user).call(oldrev, newrev, ref, force_push)
  end
end
