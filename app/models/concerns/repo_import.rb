module RepoImport
  extend ActiveSupport::Concern

  def import?
    import_url.present?
  end

  def repo_fetch_key
    "repo_fetch_#{id}"
  end

  def repo_fetch_times_key
    "repo_fetch_times_#{id}"
  end

  def repo_fetch_jid_key
    "repo_fetch_jid_#{id}"
  end

  def repo_fetch_error_message_key
    "repo_fetch_error_message_#{id}"
  end

  def record_fetch_times
    Rails.cache.incr(repo_fetch_times_key)
  end

  def fetch_times
    Rails.cache.get(repo_fetch_times_key).to_i
  end

  def fetch_jid
    Rails.cache.get(repo_fetch_jid_key)
  end

  def del_fetch
    Rails.cache.delete_multi([ repo_fetch_key, repo_fetch_times_key, repo_fetch_jid_key ])
  end

  def cancel_import
    if Sidekiq::Queue.new('remote_fetch').find_job(fetch_jid).try(:delete)
      del_fetch
      destroy if last_push_at.blank?
      destroyed?
    end
  end

  def import_state
    message = state = state_text = nil
    jid, times = fetch_jid, fetch_times

    if import_url.blank?
      nil
    elsif last_push_at.present? && jid.nil?
      state, state_text = 3, 'Import completed'

    elsif jid && times > 0
      state, state_text = 2, 'In progress'

    elsif jid || (persisted? && created_at + 1.minute > Time.now)
      state, state_text = 1, 'Waiting'

    else
      if errors.present?
        message = errors.full_messages.first
      else
        error_message = fetch_error_message
        fetch_error_messages = {
          'network_error'      => 'Code pull failed, please try again later',
          'account_error'      => 'Code pull failed, it may be due to insufficient account permissions or mismatched account passwords',
          'fetch_failed'       => 'Failed to pull code',
          'not_support_shallow' => 'Shallow repositories are not supported',
          'host_error'         => 'Repository import address is incorrect'
        }
        message = fetch_error_messages[error_message] if error_message.present?
        message ||= 'Failed to fetch code'
      end
      state, state_text = 4, 'Import failed'
    end

    { state:, state_text:, message: }
  end

  def repo_fetch_key_cache(url, jid = nil)
    Rails.cache.setex(repo_fetch_key, Gitskiff::GitalyClient.max_timeout, url)
    Rails.cache.setex(repo_fetch_times_key, Gitskiff::GitalyClient.max_timeout, 0)
    Rails.cache.setex(repo_fetch_jid_key, Gitskiff::GitalyClient.max_timeout, jid) if jid
  end

  def in_fetch
    @in_fetch ||= Rails.cache.get(repo_fetch_key)
  end

  def fetch_error_message
    Rails.cache.get(repo_fetch_error_message_key)
  end

  def set_fetch_error_message(message)
    code = if message =~ /Could not resolve host/im
             'network_error'
           elsif message =~ /Invalid username or password|could not read Username/im
             'account_error'
           elsif message == 'host_error'
             'host_error'
           elsif message.include?('did not send all necessary objects')
             'not_support_shallow'
           else
             'fetch_failed'
           end

    Rails.cache.setex(repo_fetch_error_message_key, Gitskiff::GitalyClient.max_timeout, code)
  end

  def del_fetch_error_message
    Rails.cache.delete_multi(Array(repo_fetch_error_message_key))
  end

  def after_fetch_succeed(refs_changed: true)
    del_fetch
    del_fetch_error_message
    if refs_changed
      update(last_activity_at: Time.now, last_push_at: Time.now)
    else
      update(last_activity_at: Time.now)
    end

    reload_repository
    return if repository.empty?

    update_default_branch
    update_lang_stats
    set_contributors_count
    repository.expire_cache
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_exists_cache
    repository.copy_gitattributes(get_default_branch)
    save_readme
    update_files_count
    update_commits_count
    async_update_size
    set_forbid_force_push
  end

  def after_fetch_failed(message, times = 3)
    return if fetch_times < times

    set_fetch_error_message(message)
    del_fetch
  end

  def can_sync_default_branch?
    github_or_gitskiff = import_url.present? ? %w[github.com gitskiff.com].include?(URI(import_url).host) : false
    github_or_gitskiff || parent.present?
  end

  module ClassMethods
    def import_repo_limit
      3.gigabytes
    end
  end
end
