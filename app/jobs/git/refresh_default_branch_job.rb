# frozen_string_literal: true

class Git::RefreshDefaultBranchJob < ApplicationJob
  queue_as :post_receive

  def perform(repo_id)
    Repo.find(repo_id).after_update_default_branch
  end
end
