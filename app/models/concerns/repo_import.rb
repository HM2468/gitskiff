# frozen_string_literal: true

# Repository import: Repos::CreateService#import_repository queues
# Repository::ImportJob (a remote Git source) or Repository::ImportInternalJob
# (another repository of this instance). The state of one import is a single
# cache entry per repository — `repo_import:<id>`, { status, attempts, jid,
# error } — kept for as long as a fetch may run (GitalyClient.max_timeout) and
# moved only by the named transitions:
#
#   waiting      the job is queued: start_import!
#     → in_progress   the job began: import_started! (attempts + 1)
#     → failed        the source URL is forbidden, nothing is queued: fail_import!
#   in_progress  the job is fetching
#     → completed     after_fetch_succeed
#     → failed        after_fetch_failed (the error code on `error`)
#
# completed and failed stay until the entry expires so import_state can report
# them; once it has expired the repository row decides (last_push_at). The
# repository and branch policies refuse pushes and branch changes while the
# import is waiting or in progress (in_fetch).
module RepoImport
  extend ActiveSupport::Concern

  STATUSES = %w[waiting in_progress completed failed].freeze
  IMPORTING_STATUSES = %w[waiting in_progress].freeze

  # import_state's numbers, for an operator script (docs/repo_import.md)
  STATE_NUMBERS = { 'waiting' => 1, 'in_progress' => 2, 'completed' => 3, 'failed' => 4 }.freeze
  STATE_TEXTS = { 'waiting' => 'Waiting', 'in_progress' => 'In progress', 'completed' => 'Import completed',
                  'failed' => 'Import failed' }.freeze

  # What an operator can do about a failure, by error code
  ERROR_MESSAGES = {
    'network_error'      => 'Code pull failed, please try again later',
    'account_error'      => 'Code pull failed, it may be due to insufficient account permissions or mismatched account passwords',
    'fetch_failed'       => 'Failed to pull code',
    'not_support_shallow' => 'Shallow repositories are not supported',
    'host_error'         => 'Repository import address is incorrect'
  }.freeze

  def import?
    import_url.present?
  end

  def import_cache_key
    "repo_import:#{id}"
  end

  # The entry's fields (string keys: it round-trips through the cache
  # serializer); empty once it has expired or was never written
  def import_entry
    Rails.cache.read(import_cache_key) || {}
  end

  def import_status
    import_entry['status']
  end

  def in_fetch
    IMPORTING_STATUSES.include?(import_status)
  end

  # ∅ → waiting: the job is queued and the entry is written in the same
  # request, so a repository with an import URL is never without a state.
  # The source URL is deliberately not kept: it may carry credentials
  def start_import(jid:)
    write_import_entry('status' => 'waiting', 'attempts' => 0, 'jid' => jid, 'error' => nil)
  end

  # → in_progress: the job started. A job that runs again (a re-delivery, an
  # operator's re-run) is one more attempt, and an entry that expired while
  # the job waited is written anew
  def import_started!
    entry = import_entry
    write_import_entry(entry.merge('status' => 'in_progress', 'attempts' => entry['attempts'].to_i + 1, 'error' => nil))
  end

  # → failed: error is one of ERROR_MESSAGES' codes. The import jobs do not
  # retry (sidekiq_options retry: 0), so a failure is final
  def fail_import!(error)
    write_import_entry(import_entry.merge('status' => 'failed', 'error' => error))
  end

  def import_jid
    import_entry['jid']
  end

  def import_error
    import_entry['error']
  end

  # { state:, state_text:, message: } — 1 waiting, 2 in progress, 3 completed,
  # 4 failed. The entry decides; once it has expired, a repository with an
  # import URL and a push is completed and one without is failed. The grace
  # minute covers a saved row whose entry is not written yet; a record that
  # was never saved (CreateService's invalid repository) is failed and reports
  # its validation errors
  def import_state
    return if import_url.blank?

    status = import_status
    unless STATUSES.include?(status)
      status = if last_push_at.present?
                 'completed'
               elsif persisted? && created_at + 1.minute > Time.current
                 'waiting'
               else
                 'failed'
               end
    end

    message = nil
    if status == 'failed'
      message = errors.full_messages.first if errors.present?
      message ||= ERROR_MESSAGES.fetch(import_error, 'Failed to fetch code')
    end
    { state: STATE_NUMBERS.fetch(status), state_text: STATE_TEXTS.fetch(status), message: }
  end

  # Operator cancel: removes the queued job and, with it, a repository that
  # never received a push. The import jobs do not retry, so a job that already
  # started runs to its end and nothing is cancelled. Returns whether the
  # repository was destroyed
  def cancel_import
    jid = import_jid
    queues = [ Repository::ImportJob, Repository::ImportInternalJob ].map(&:queue_name)
    return false unless jid && queues.any? { |name| Sidekiq::Queue.new(name).find_job(jid)&.delete }

    Rails.cache.delete(import_cache_key)
    destroy if last_push_at.blank?
    destroyed?
  end

  def after_fetch_succeed(refs_changed: true)
    write_import_entry(import_entry.merge('status' => 'completed', 'error' => nil))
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

  def after_fetch_failed(message)
    fail_import!(import_error_code(message))
  end

  private

  def write_import_entry(entry)
    Rails.cache.write(import_cache_key, entry, expires_in: GitalyClient.max_timeout)
  end

  # The job's error text, reduced to the code an operator can act on
  def import_error_code(message)
    case message
    when /Could not resolve host/im then 'network_error'
    when /Invalid username or password|could not read Username/im then 'account_error'
    when 'host_error' then 'host_error'
    else message.include?('did not send all necessary objects') ? 'not_support_shallow' : 'fetch_failed'
    end
  end
end
