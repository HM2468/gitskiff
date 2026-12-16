# frozen_string_literal: true

module Lfsd
  # Removes a deleted repository's object links in lfsd (enqueued by
  # Repo#on_repo_commit). Idempotent: a repository without links answers
  # 0, so a retry after a failure is harmless. The objects themselves are
  # left to lfsd's janitor, which deletes the ones no other repository has.
  # A repository created later under the same path starts with nothing,
  # since lfsd keys links by repository id.
  class UnlinkRepoJob < ApplicationJob
    queue_as :default
    sidekiq_options retry: 5

    def perform(repo_id)
      Lfsd::Client.new.unlink_repo(repo_id)
    end
  end
end
