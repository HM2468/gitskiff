# frozen_string_literal: true

module GitApi
  # Runs before refs change. Objects are queried through Gitaly, including the
  # incoming quarantine, rather than inferred from pack or loose-file sizes.
  class PushValidationService
    Rejected = Class.new(StandardError)
    DeadlineExceeded = Class.new(StandardError)
    TIME_BUDGET = 50
    BATCH_SIZE = 200
    BlobMetadata = Struct.new(:id, :size)

    def initialize(subject, user, revisions)
      @subject, @user, @revisions = subject, user, revisions
      @quota_subject = subject.is_a?(WikiSpace) ? subject.repo : subject
      @repository = GitObject::Repository.new(subject.storages, subject.disk_path, subject.gl_repository, subject.path_with_namespace)
      @commits = GitalyClient::CommitService.new(@repository)
      @deadline = monotonic_time + TIME_BUDGET
    end

    def validate!
      return if @revisions.empty? # A deletion introduces no objects.

      validate_blobs!
      validate_commits! if push_config && commit_rules?
      remaining_time
    end

    private

    def remaining_time
      remaining = @deadline - monotonic_time
      raise DeadlineExceeded, 'Push validation timed out' unless remaining.positive?

      [remaining, GitalyClient.medium_timeout].min
    end

    def monotonic_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def push_config
      return @push_config if defined?(@push_config)

      config = @quota_subject.fetch_push_config_without_create
      @push_config = config if config&.allow_invoke?(@quota_subject, @user)
    end

    def quarantine?
      GitObject::HookEnv.all(@subject.gl_repository)['GIT_OBJECT_DIRECTORY_RELATIVE'].present?
    end

    def each_new_object(objects)
      objects.each_slice(BATCH_SIZE) do |batch|
        remaining_time
        existing = quarantine? ? @commits.object_existence_map(batch.map(&:id), timeout: remaining_time) : {}
        batch.each do |object|
          remaining_time
          yield object unless existing[object.id]
        end
      end
    end

    def validate_blobs!
      limits = [@quota_subject.single_file_limit]
      limits << push_config.max_file_size if push_config&.restrict_file_size?
      # Both limits use MB, and zero means unlimited. Missing/invalid values
      # are configuration errors, never an implicit unlimited allowance.
      limits = limits.map do |limit|
        value = Float(limit, exception: false)
        raise Rejected, 'Invalid file size limit' unless value&.finite? && value >= 0
        value
      end
      limit = limits.select(&:positive?).min
      return unless limit

      repository = @repository.gitaly_repository
      if quarantine?
        repository.git_alternate_object_directories.clear
        request = Gitaly::ListAllBlobsRequest.new(repository:, limit: 0, bytes_limit: 0)
        rpc = :list_all_blobs
      else
        request = Gitaly::ListBlobsRequest.new(repository:, revisions: @revisions + %w[--not --all], limit: 0, bytes_limit: 0)
        rpc = :list_blobs
      end
      responses = GitalyClient.call(@repository.storage, :blob_service, rpc, request, timeout: remaining_time)
      # Metadata only: no blob contents are transferred or decompressed in Rails.
      objects = Enumerator.new do |yielder|
        responses.each do |response|
          response.blobs.each do |blob|
            remaining_time
            yielder << BlobMetadata.new(blob.oid, blob.size) if blob.size > limit * 1.megabyte
          end
        end
      end
      each_new_object(objects) do |blob|
        raise Rejected, "Blob #{blob.id} exceeds the maximum file size of #{limit} MB (#{blob.size} bytes)"
      end
    end

    def commit_rules?
      push_config.restrict_commit_message? || push_config.restrict_author_email_suffix? ||
        push_config.require_author_email_registered? || push_config.restrict_push_own_commit? ||
        push_config.require_registered_author?
    end

    def validate_commits!
      pattern = Regexp.new(push_config.commit_message_regex, timeout: remaining_time) if push_config.restrict_commit_message?
      emails = @user.commit_emails.map(&:downcase)
      registered = Hash.new { |known, email| known[email] = User.find_by_commit_email(email).present? }
      commits = @commits.list_new_commits(@revisions, allow_quarantine: true, timeout: remaining_time)
      each_new_object(commits) do |commit|
        author = commit.author_email.to_s
        if pattern
          # Use the remaining budget for each match, including late commits.
          message = full_message(commit).strip
          matcher = Regexp.new(pattern.source, timeout: remaining_time)
          unless matcher.match?(message)
            raise Rejected, "#{commit.id}: Commit message does not match the required pattern"
          end
        end
        if push_config.restrict_author_email_suffix? && !push_config.author_email_suffixes.any? { |suffix| author.end_with?(suffix) }
          raise Rejected, "#{commit.id}: Author email does not match the allowed suffixes"
        end
        if push_config.require_author_email_registered? && !emails.include?(author.downcase)
          raise Rejected, "#{commit.id}: Author email is not registered for the pusher"
        end
        if push_config.restrict_push_own_commit? && (author != commit.committer_email || !emails.include?(author.downcase))
          raise Rejected, "#{commit.id}: Author and committer must match and belong to the pusher"
        end
        if push_config.require_registered_author? && !registered[author.downcase]
          raise Rejected, "#{commit.id}: Author email does not belong to a registered user"
        end
      end
    rescue RegexpError => error
      raise Rejected, "Invalid commit message rule: #{error.message}"
    rescue Regexp::TimeoutError
      raise DeadlineExceeded, 'Commit message rule timed out'
    end

    def full_message(commit)
      raw = commit.raw_commit
      return commit.message.to_s unless raw && raw.body_size > raw.body.bytesize

      # GitObject::Commit normally substitutes a display placeholder for very
      # large messages. Rules must inspect the full message, never that text.
      message = @commits.get_commit_messages([commit.id], timeout: remaining_time).fetch(commit.id) do
        raise IOError, 'Missing commit message response'
      end
      raise IOError, 'Incomplete commit message response' unless message.bytesize == raw.body_size

      Gitskiff::EncodingHelper.encode!(message)
    end
  end
end
