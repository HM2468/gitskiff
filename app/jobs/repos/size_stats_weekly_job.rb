# frozen_string_literal: true

# Weekly (config/sidekiq_cron.yml): counts the on-disk size of the
# repositories pushed to during the last week. The size is a reference value
# (RepoSizeStats): a repository is counted when it is imported, first pushed,
# cleared or garbage collected, and otherwise here — never per push. A
# repository without a push in the window is skipped: nothing changed it (a
# merge or an edit through the web adds a commit, not objects). The
# repositories are handed out in batches, one SizeBatchJob each, so the run is
# neither one hour-long job nor a burst of concurrent `du`s.
class Repos::SizeStatsWeeklyJob < ApplicationJob
  queue_as :common
  sidekiq_options retry: 0

  PUSHED_WITHIN = 1.week
  BATCH_SIZE = 200

  def perform
    batches = 0

    pushed_last_week.in_batches(of: BATCH_SIZE) do |batch|
      Repos::SizeBatchJob.perform_later(batch.ids)
      batches += 1
    end

    Gitskiff::AppLogger.info("#{self.class.name}: #{batches} batches of up to #{BATCH_SIZE} repositories")
  end

  private

  # last_push_at moves with every push (Event) and with an import; archived
  # repositories are read-only and keep the size they were counted at
  def pushed_last_week
    Repo.unarchived.where(last_push_at: PUSHED_WITHIN.ago..)
  end
end
