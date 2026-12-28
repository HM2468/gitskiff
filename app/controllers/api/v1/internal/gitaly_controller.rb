# frozen_string_literal: true

# POST /api/v1/internal/{allowed,pre_receive,post_receive} — called by gitaly's
# hook manager (GitLabHookManager) for every ref update: SSH/HTTP pushes via
# gitaly-hooks and web operations (merge / revert / online edit) via
# UpdaterWithHooks. This is the platform-level refs authorization that used
# to exist only in pushguard's pre-receive, now shared by both paths.
class Api::V1::Internal::GitalyController < Api::V1::Internal::BaseController
  BRANCH_PREFIX = 'refs/heads/'
  TAG_PREFIX = 'refs/tags/'

  # POST /api/v1/internal/allowed
  # Body (from gitaly internal/gitlab/http_client.go allowedRequest):
  #   gl_repository: "repo-<id>"
  #   changes: lines of "<oldrev> <newrev> <refname>"
  #   protocol: "ssh" | "http" | "web"
  #   user_id / key_id / username: exactly one, split from GL_ID
  # Response must be HTTP 200 with { status:, message: } — gitaly only
  # parses the body on 2xx/3xx (http_client.go Allowed).
  def allowed
    body = JSON.parse(request.body.read)

    subject = find_subject(body['gl_repository'])
    return render json: { status: false, message: 'Repository not found' } if subject.nil?

    GitObject::HookEnv.set(body['gl_repository'], parse_hook_env(body['env']))
    branches, tags, revisions = parse_changes(body['changes'])

    result = GitApi::PreReceiveService.new(
      subject.path_with_namespace,
      subject:,
      user_id: body['user_id'],
      key_id: body['key_id'],
      branches:,
      tags:,
      revisions:,
      protocol: body['protocol'],
      request:
    ).call

    if result[:result] == GitApi::BaseService::STATUS_SUCCESS
      Git::ReceivePushService.prepare!(body, subject)
      render json: { status: true }
    else
      render json: { status: false, message: result[:message] }
    end
  rescue GitApi::PushValidationService::DeadlineExceeded, GRPC::DeadlineExceeded
    render json: { status: false, message: 'Push validation timed out' }, status: :service_unavailable
  rescue GitApi::PushValidationService::Rejected => error
    render json: { status: false, message: error.message }
  rescue Lfsd::LfsServerUnavailable => error
    Rails.logger.error("Push validation failed: #{error.class}: #{error.message}")
    render json: { status: false, message: 'Unable to validate LFS objects' }, status: :service_unavailable
  rescue JSON::ParserError, ArgumentError => error
    render json: { status: false, message: error.message }, status: :bad_request
  rescue GRPC::BadStatus, IOError => error
    Rails.logger.error("Push validation failed: #{error.class}: #{error.message}")
    render json: { status: false, message: 'Unable to validate incoming objects' }, status: :service_unavailable
  end

  # POST /api/v1/internal/pre_receive
  # Upstream increments a Redis reference counter used to track in-flight
  # pushes; gitskiff has no consumer for it, so acknowledge unconditionally.
  # Gitaly rejects the push when this returns false (prereceive.go).
  def pre_receive
    render json: { reference_counter_increased: true }
  end

  # POST /api/v1/internal/post_receive
  # Persist the full successful push before asking Sidekiq to process it.
  def post_receive
    Git::ReceivePushService.call(JSON.parse(request.body.read))
    render json: { reference_counter_decreased: true, messages: [] }
  rescue ArgumentError, KeyError, JSON::ParserError => error
    render json: { reference_counter_decreased: false, messages: [ { type: 'basic', message: error.message } ] }, status: :bad_request
  rescue => error
    Rails.logger.error("Post-receive ingestion failed: #{error.class}: #{error.message}")
    render json: { reference_counter_decreased: false, messages: [ { type: 'basic', message: 'Post-processing failed; check the push receipt for recovery.' } ] }, status: :service_unavailable
  end

  private

  def parse_hook_env(value)
    env = value.is_a?(String) ? JSON.parse(value) : (value || {})
    raise ArgumentError, 'Invalid hook environment' unless env.is_a?(Hash)

    object_dir = env['GIT_OBJECT_DIRECTORY_RELATIVE']
    alternates = env['GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE']
    unless (object_dir.nil? || object_dir.is_a?(String)) &&
           (alternates.nil? || (alternates.is_a?(Array) && alternates.all? { |path| path.is_a?(String) }))
      raise ArgumentError, 'Invalid quarantine directories'
    end
    env
  end

  # gl_repository is "repo-<id>" (StoragesAndDiskPath#gl_repository);
  # anything else resolves to no subject
  def find_subject(gl_repository)
    type, id = gl_repository.to_s.split('-')
    Repo.find_by(id:) if type == 'repo'
  end

  # changes is newline-separated "<oldrev> <newrev> <refname>". Returns
  # short branch/tag names and non-deleted target OIDs. Deletions are included
  # in the branch/tag permission checks on purpose — this
  # matches pushguard's HookContext#Branches(), and protected/readonly
  # branch rules must also block branch deletion.
  def parse_changes(changes)
    branches = []
    tags = []
    revisions = []
    seen = Set.new
    raise ArgumentError, 'Missing reference changes' if changes.blank?

    changes.to_s.each_line do |line|
      parts = line.split
      oldrev, newrev, refname = parts
      unless parts.size == 3 && oldrev&.match?(Gitskiff::Regex::SHA1_OID) && newrev&.match?(Gitskiff::Regex::SHA1_OID) && refname&.start_with?('refs/') && seen.add?(refname)
        raise ArgumentError, 'Invalid reference change'
      end
      revisions << newrev unless newrev == GitObject::BLANK_SHA || newrev == oldrev

      if refname.start_with?(BRANCH_PREFIX)
        branches << refname.delete_prefix(BRANCH_PREFIX)
      elsif refname.start_with?(TAG_PREFIX)
        tags << refname.delete_prefix(TAG_PREFIX)
      end
    end

    [ branches, tags, revisions.uniq ]
  end
end
