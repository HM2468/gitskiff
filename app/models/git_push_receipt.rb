# frozen_string_literal: true

# One push, from /allowed to the last ref effect. The status is the push
# pipeline's state machine; every move is one of the named transitions below
# (mark_pending!, enqueue!, mark_processed!, discard! and the class-level
# sweep) — never an `update(status:)` from a job or a service:
#
#   prepared   /allowed took the pre-write baseline (the row is created here)
#     → pending        /post_receive stored the successful changes: mark_pending!
#     → discarded      no post-receive within RecoverPushesJob::PREPARED_TIMEOUT:
#                      discard_prepared_older_than!
#   pending    Git::PostReceiveJob works through the refs (cursor); recovery
#              re-enqueues a pending receipt whose job never ran
#     → processed      the last ref is done: mark_processed!
#     → discarded      the repository is gone: discard!
#   missing_pre_receive   /post_receive found no prepared row (ReceivePushService
#                     creates the row that way): kept for investigation, never
#                     processed
#
# processed, discarded and missing_pre_receive are final (ended?): recovery
# leaves them alone and Git::PushReceiptCleanupJob deletes them after its
# RETENTION. pending is the only status recovery re-enqueues.
# == Schema Information
#
# Table name: git_push_receipts
#
#  id            :bigint(8)        not null, primary key
#  baseline_oids :jsonb            not null
#  cursor        :integer          default(0), not null
#  enqueued_at   :datetime
#  gl_repository :string           not null
#  identifier    :string
#  initialized   :boolean          default(FALSE), not null
#  last_error    :text
#  metadata      :jsonb            not null
#  processed_at  :datetime
#  raw_changes   :text             default(""), not null
#  status        :string           default("prepared"), not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  push_id       :string           not null
#
# Indexes
#
#  index_git_push_receipts_on_push_id                 (push_id) UNIQUE
#  index_git_push_receipts_on_status_and_enqueued_at  (status,enqueued_at)
#
class GitPushReceipt < ActiveRecord::Base
  STATUSES = %w[prepared pending processed discarded missing_pre_receive].freeze
  ENDED_STATUSES = %w[processed discarded missing_pre_receive].freeze

  has_many :tasks, class_name: 'GitPushTask', dependent: :destroy
  validates :push_id, :gl_repository, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :prepared, -> { where(status: 'prepared') }
  scope :pending, -> { where(status: 'pending') }
  scope :ended, -> { where(status: ENDED_STATUSES) }

  # Discards every receipt still prepared whose push is older than age ago:
  # Git::RecoverPushesJob's sweep, one statement for any number of rows
  def self.discard_prepared_older_than!(age, reason:)
    prepared.where(created_at: ...age.ago)
            .update_all(status: 'discarded', processed_at: Time.current, last_error: reason, updated_at: Time.current)
  end

  def prepared? = status == 'prepared'
  def pending? = status == 'pending'
  def processed? = status == 'processed'
  def missing_pre_receive? = status == 'missing_pre_receive'
  def ended? = ENDED_STATUSES.include?(status)

  def self.parse_changes(changes)
    seen = Set.new
    raise ArgumentError, 'Missing reference changes' unless changes.is_a?(String) && changes.present?
    changes.each_line.map do |line|
      parts = line.split
      oldrev, newrev, ref = parts
      unless parts.size == 3 && [ oldrev, newrev ].all? { |oid| oid.match?(Gitskiff::Regex::SHA1_OID) } && ref.start_with?('refs/') && seen.add?(ref)
        raise ArgumentError, 'Invalid or duplicate reference change'
      end
      { 'oldrev' => oldrev, 'newrev' => newrev, 'ref' => ref }
    end
  end

  def updates
    @updates ||= self.class.parse_changes(raw_changes).reject { |u| u['oldrev'] == u['newrev'] }
  end

  def user_updates = @user_updates ||= updates.select { |u| u['ref'].start_with?('refs/heads/', 'refs/tags/') }
  def bulk_push? = user_updates.size >= metadata.fetch('bulk_push_refs_threshold')

  # Every receipt is a repository's; a leftover of another type (a push from
  # before that feature was removed) is not found, so the job discards it
  # like the receipt of a deleted repository
  def subject
    type, subject_id = gl_repository.split('-', 2)
    raise ActiveRecord::RecordNotFound, "Unknown repository type #{type.inspect}" unless type == 'repo'

    Repo.find(subject_id)
  end

  def actor
    case identifier
    when /\Auser-(\d+)\z/ then User.find(Regexp.last_match(1))
    when /\Akey-(\d+)\z/ then Key.find(Regexp.last_match(1)).user
    else raise ArgumentError, 'Invalid push actor'
    end
  end

  def raw_repository
    target = subject
    GitObject::Repository.new(target.storages, target.disk_path, target.gl_repository, target.path_with_namespace)
  end

  def commits_since_baseline(repository, tips)
    client = Gitaly::Client::CommitService.new(repository)
    baseline = baseline_oids.dup
    begin
      client.list_commits(baseline.empty? ? tips : tips + [ '--not' ] + baseline)
    rescue GRPC::Internal => error
      missing_oid = error.details[/\bbad object ([0-9a-f]{40})\b/, 1]
      # An unreachable snapshot ref can be pruned while a receipt waits.
      # Missing pushed tips and errors unrelated to the baseline still fail.
      raise unless missing_oid && !tips.include?(missing_oid) && baseline.delete(missing_oid)

      Rails.logger.warn("Push receipt #{id}: baseline object #{missing_oid} is unavailable")
      retry
    end
  end

  # /post_receive without the prepared row (ReceivePushService creates it):
  # the changes are kept for investigation, never processed. A missing
  # pre-write snapshot is an explicit error for the new protocol, never a
  # fallback that silently invents commit history. Sets the attributes of a
  # new record; the caller saves it
  def mark_missing_pre_receive(gl_repository:, raw_changes:, identifier:)
    self.attributes = { gl_repository:, raw_changes:, identifier:, status: 'missing_pre_receive',
                        last_error: 'Missing pre-receive snapshot' }
  end

  # /post_receive: the successful changes are stored and the receipt is ready
  # to be enqueued. A repeated callback of a receipt that is already pending
  # (or ended) is not a move: ReceivePushService checks it against the stored
  # changes instead
  def mark_pending!(changes:, identifier:, metadata:)
    raise ArgumentError, "Push receipt #{id} is #{status}, not prepared" unless prepared?

    update!(identifier:, raw_changes: changes, status: 'pending', metadata:)
  end

  # PostReceiveJob finished the last ref: ref processing and durable child-task
  # creation are complete (the child tasks may still be queued or running)
  def mark_processed!
    update!(status: 'processed', processed_at: Time.current, last_error: nil)
  end

  # The receipt ends without being processed; reason stays on last_error
  def discard!(reason)
    update!(status: 'discarded', processed_at: Time.current, last_error: reason)
  end

  # Capture jobs in the same DB transaction as the ref checkpoint. Queue
  # outages cannot lose feature jobs after the checkpoint has committed.
  def defer_job(job_class, *args)
    @task_sequence = (@task_sequence || 0) + 1
    tasks.create!(task_key: "#{@task_phase || cursor}:#{@task_sequence}", payload: job_class.new(*args).serialize)
  end

  def reset_task_sequence!(phase = cursor)
    @task_phase = phase
    @task_sequence = 0
  end

  # Hands the receipt to Git::PostReceiveJob; the enqueue timestamp is what
  # recovery reads to re-enqueue a receipt whose job never ran
  def enqueue!
    job = Git::PostReceiveJob.perform_later(id)
    raise IOError, 'Post-receive enqueue was aborted' unless job && job.successfully_enqueued?
    update_columns(enqueued_at: Time.current, last_error: nil)
    job
  rescue => error
    update_columns(last_error: "#{error.class}: #{error.message}")
    raise
  end
end
