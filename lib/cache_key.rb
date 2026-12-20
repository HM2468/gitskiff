# frozen_string_literal: true

module CacheKey
  extend self

  def note_markdown(note)
    "markdown/#{note.cache_key}"
  end

  def branch_sync_events(repo_id, last_id)
    "branch:sync:events:#{repo_id}:#{last_id}"
  end

  def branch_sync_lock(repo_id)
    "branch:sync:lock:#{repo_id}"
  end

  def branch_name_limit(repo_id)
    "branch:name_limit:#{repo_id}"
  end
end
