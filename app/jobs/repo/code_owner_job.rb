# frozen_string_literal: true

class Repo::CodeOwnerJob < ApplicationJob
  queue_as :code_owner_check
  sidekiq_options retry: 0

  def perform(repo_id, commit_id, branch_name)
    repo = Repo.find_by(id: repo_id)
    return unless repo.present?
    return unless is_head_commit?(repo, commit_id, branch_name)

    PullRequest.where(state: 'opened', source_repo: repo.id, source_branch: branch_name).find_in_batches(batch_size: 500) do |prs|
      update_pr_code_owners prs
    end

    repo.pull_requests.where(state: 'opened', target_branch: branch_name).find_in_batches(batch_size: 500) do |prs|
      update_pr_code_owners prs
    end
  end

  private

  def is_head_commit?(repo, commit_id, branch_name)
    repo.repository.commit(branch_name).id == commit_id
  rescue => e
    Gitskiff::AppLogger.error "[Repo::CodeOwnerJob] error_when_get_pr_commit | #{e}"
    false
  end

  def update_pr_code_owners(prs)
    prs.each do |pr|
      Repos::CodeOwners::CheckService.new(pr).call
    end
  end
end
