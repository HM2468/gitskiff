# frozen_string_literal: true

module CacheKey
  extend self

  def external_repo_size(uri)
    "#{uri.host}/#{uri.path[1..-1].sub(/\.git$/i, '')}_repo_size"
  end

  def pull_requests_active_count(repo_id)
    "#{repo_id}_pull_requests_active_count"
  end

  def note_markdown(note)
    "markdown/#{note.cache_key}"
  end

  def group_language_percents(group_id)
    "group_language_percents_#{group_id}"
  end

  def diffs(repo_path, from, to, mode = nil, hide_whitespace = false)
    mode = nil if mode != 'parallel'
    "#{repo_path}:repo_diffs:#{from}_#{to}:#{mode}:#{hide_whitespace}"
  end

  def change_username_number_cahce_key(type, id)
    type == 'User' ? "users:#{id}:change_username_count" : "groups:#{id}:change_username_count"
  end

  def user_gpg_keys_cache_key(id)
    "@user:gpg_keys:#{id}"
  end

  def repo_path_history_with_space(space_path, repo_path)
    "repo_path_history:#{space_path}:#{repo_path}".downcase
  end

  def repo_path_history_with_repo_id(repo_id)
    "repo_path_history:repo_id:#{repo_id}"
  end

  def namespace_path_history_only_path(space_path)
    "space_path_history:#{space_path}".downcase
  end

  def namespace_path_history_with_space_id(space_id)
    "space_path_history:space_id:#{space_id}"
  end

  def alipay_auth_limit_key(user_id)
    "#{user_id}_limit_alipay_auth"
  end

  def send_email_code_key(user_id)
    "send_email_code_#{user_id}"
  end

  def own_other_collaborators(ticket_id)
    "ticket:own_other_collaborators:#{ticket_id}"
  end

  def review_cache_key(pull_request_id)
    "pull_request:reviews:#{pull_request_id}"
  end

  def ref_pull_request_ids(pull_request_id)
    "pull_request:ref_pull_requests:#{pull_request_id}"
  end

  def user_team_groups(user_id)
    "user_team_groups:#{user_id}"
  end

  def sort_key(key)
    key = key.to_s
    key = Digest::MD5.hexdigest(key) if key.size >= 32
    key
  end

  def default_reviewers_cache_key(repo_id)
    "repo:default_reviewers:#{repo_id}"
  end

  def default_testers_cache_key(repo_id)
    "repo:default_testers:#{repo_id}"
  end

  def tours_key
    'tour:all'
  end

  def latest_release(id)
    "repo:latest_release:#{id}"
  end

  def really_protected_branches_list(repo_id)
    "repo:really_protected_branches:#{repo_id}"
  end

  def tmp_branch_sync_repo_event(repo_id, last_id)
    "tmp:repo_events:#{repo_id}:#{last_id}"
  end

  def repo_branch_sync_lock_key(repo_id)
    "repo:branch:sync:lock:#{repo_id}"
  end

  def branch_name_limit_key(repo_id)
    "repo:branch_name_limit:#{repo_id}"
  end

  def repo_template_file(type, repo_id, last_push_at, default_branch)
    "repo:template_file:#{type}:#{repo_id}:#{last_push_at}:#{default_branch}"
  end

  def repo_template(type, repo_id, last_push_at, default_branch)
    "repo:template:#{type}:#{repo_id}:#{last_push_at}:#{default_branch}"
  end

  def repo_template_file(type, repo_id, last_push_at, default_branch)
    "repo:template_file:#{type}:#{repo_id}:#{last_push_at}:#{default_branch}"
  end
end
