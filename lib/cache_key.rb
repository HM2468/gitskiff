# frozen_string_literal: true

module CacheKey
  extend self

  def pr_active_count(repo_id)
    "repo:#{repo_id}:pr_active_count"
  end

  def note_markdown(note)
    "markdown/#{note.cache_key}"
  end

  def pr_diffs(repo_path, from, to, mode = nil, hide_whitespace = false)
    mode = nil if mode != 'parallel'
    "pr:diffs:#{repo_path}:#{from}:#{to}:#{mode}:#{hide_whitespace}"
  end

  def user_gpg_keys(id)
    "user:#{id}:gpg_keys"
  end

  def repo_path_history(space_path, repo_path)
    "path_history:repo:#{space_path}:#{repo_path}".downcase
  end

  def repo_path_history_by_id(repo_id)
    "path_history:repo_id:#{repo_id}"
  end

  def namespace_path_history(space_path)
    "path_history:namespace:#{space_path}".downcase
  end

  def namespace_path_history_by_id(space_id)
    "path_history:namespace_id:#{space_id}"
  end

  def ticket_collaborators(ticket_id)
    "ticket:#{ticket_id}:collaborators"
  end

  def pr_reviews(pull_request_id)
    "pr:#{pull_request_id}:reviews"
  end

  def pr_ref_ids(pull_request_id)
    "pr:#{pull_request_id}:ref_ids"
  end

  def repo_default_reviewers(repo_id)
    "repo:#{repo_id}:default_reviewers"
  end

  def repo_latest_release(repo_id)
    "repo:#{repo_id}:latest_release"
  end

  def repo_protected_branches(repo_id)
    "repo:#{repo_id}:protected_branches"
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

  def repo_template_file(type, repo_id, last_push_at, default_branch)
    "repo:template_file:#{type}:#{repo_id}:#{last_push_at}:#{default_branch}"
  end

  def repo_template(type, repo_id, last_push_at, default_branch)
    "repo:template:#{type}:#{repo_id}:#{last_push_at}:#{default_branch}"
  end

  def ticket_template(locale)
    "ticket:template:#{locale}"
  end
end
