# frozen_string_literal: true

# Counts one batch of repositories for Repos::SizeStatsWeeklyJob, one after
# another: the repo queue runs a few of these at once, and counting in
# sequence keeps that from becoming a burst of concurrent `du`s. A
# repository that fails to count is logged and skipped — the rest of the
# batch still gets its number, and the next weekly run counts it again.
class Repos::SizeBatchJob < ApplicationJob
  queue_as :repo
  sidekiq_options retry: 3

  def perform(repo_ids)
    started_at = Time.current
    repos = Repo.where(id: repo_ids).order(:id).to_a
    counted = 0

    repos.each do |repo|
      begin
        repo.recount_size
        counted += 1
      rescue => e
        Gitskiff::AppLogger.error("#{self.class.name}: repo #{repo.id} not counted: #{e.class}: #{e.message}")
      end
    end

    Gitskiff::AppLogger.info("#{self.class.name}: counted #{counted} of #{repos.size} repositories in #{(Time.current - started_at).round(1)}s")
  end
end
