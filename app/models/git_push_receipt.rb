# frozen_string_literal: true

class GitPushReceipt < ActiveRecord::Base
  has_many :tasks, class_name: 'GitPushTask', dependent: :destroy
  validates :push_id, :gl_repository, presence: true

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

  # Every receipt is a repository's; a leftover of another type (a wiki push
  # from before repository wikis were removed) is not found, so the job
  # discards it like the receipt of a deleted repository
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
    client = GitalyClient::CommitService.new(repository)
    baseline = baseline_oids.dup
    begin
      client.list_commits(baseline.empty? ? tips : tips + ['--not'] + baseline)
    rescue GRPC::Internal => error
      missing_oid = error.details[/\bbad object ([0-9a-f]{40})\b/, 1]
      # An unreachable snapshot ref can be pruned while a receipt waits.
      # Missing pushed tips and errors unrelated to the baseline still fail.
      raise unless missing_oid && !tips.include?(missing_oid) && baseline.delete(missing_oid)

      Rails.logger.warn("Push receipt #{id}: baseline object #{missing_oid} is unavailable")
      retry
    end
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
