# frozen_string_literal: true

module Repos
  # Counts the repository size now (RepoSizeStats#recount_size) — the Recount
  # button of the repository size page (Insights). One `du` over the
  # repository directory, short for all but the largest repositories, so it
  # runs in the request and the page shows the new number right away. Repo
  # Admin only (the page itself is every reader's).
  class RecountSizeService < Service::RepoBase
    def call
      repo.recount_size
      success
    rescue => e
      error(e.message)
    end
  end
end
