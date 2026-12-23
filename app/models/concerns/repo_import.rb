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
    Rails.cache.increment(repo_fetch_times_key)
  end

  # The retry counter is a RedisCacheStore counter (raw integer, written by
  # increment), so it is read back with read_counter
  def fetch_times
    Rails.cache.read_counter(repo_fetch_times_key)
  end

  def fetch_jid
    Rails.cache.read(repo_fetch_jid_key)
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

    # The grace minute covers the gap before the job id is cached, not a
    # fetch that already failed
    elsif jid || (persisted? && created_at + 1.minute > Time.current && fetch_error_message.blank?)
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
    Rails.cache.write(repo_fetch_key, url, expires_in: GitalyClient.max_timeout)
    # raw: a serialized entry could not be incremented (INCRBY fails on it)
    Rails.cache.write(repo_fetch_times_key, 0, expires_in: GitalyClient.max_timeout, raw: true)
    Rails.cache.write(repo_fetch_jid_key, jid, expires_in: GitalyClient.max_timeout) if jid
  end

  def in_fetch
    @in_fetch ||= Rails.cache.read(repo_fetch_key)
  end

  def fetch_error_message
    Rails.cache.read(repo_fetch_error_message_key)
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

    Rails.cache.write(repo_fetch_error_message_key, code, expires_in: GitalyClient.max_timeout)
  end

  def del_fetch_error_message
    Rails.cache.delete_multi(Array(repo_fetch_error_message_key))
  end

  def after_fetch_succeed(refs_changed: true)
    del_fetch
    del_fetch_error_message
    if refs_changed
      update(last_activity_at: Time.current, last_push_at: Time.current)
    else
      update(last_activity_at: Time.current)
    end

    reload_repository
    return if repository.empty?

    update_default_branch
    update_lang_stats
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_exists_cache
    save_readme
    async_update_size
    set_forbid_force_push
  end

  # The fetch jobs do not retry (sidekiq_options retry: 0), so the first
  # failure is final: it records the reason and clears the fetch state.
  def after_fetch_failed(message)
    set_fetch_error_message(message)
    del_fetch
  end

  module ClassMethods
    def import_repo_limit
      3.gigabytes
    end
  end
end
