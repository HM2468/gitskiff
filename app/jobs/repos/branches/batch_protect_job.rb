# frozen_string_literal: true

class Repos::Branches::BatchProtectJob < ApplicationJob
  queue_as :branch
  sidekiq_options retry: false

  def perform(repo_id, operator_id, branch_names, options)
    repo = Repo.find_by(id: repo_id)
    operator = User.find_by(id: operator_id)
    Repos::Branches::BatchProtectService.new(repo, operator, branch_names, options).run_worker
  end
end
