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
  #   gl_repository: "repo-<id>" | "wiki_space-<id>"
  #   changes: lines of "<oldrev> <newrev> <refname>"
  #   protocol: "ssh" | "http" | "web"
  #   user_id / key_id / username: exactly one, split from GL_ID
  # Response must be HTTP 200 with { status:, message: } — gitaly only
  # parses the body on 2xx/3xx (http_client.go Allowed).
  def allowed
    body = JSON.parse(request.body.read)

    subject = find_subject(body['gl_repository'])
    return render json: { status: false, message: 'Repository not found' } if subject.nil?

    branches, tags = parse_changes(body['changes'])

    result = GitApi::PreReceiveService.new(
      subject.path_with_namespace,
      user_id: body['user_id'],
      key_id: body['key_id'],
      branches:,
      tags:,
      request:
    ).call

    if result[:result] == GitApi::BaseService::STATUS_SUCCESS
      render json: { status: true }
    else
      render json: { status: false, message: result[:message] }
    end
  end

  # POST /api/v1/internal/pre_receive
  # Upstream increments a Redis reference counter used to track in-flight
  # pushes; gitskiff has no consumer for it, so acknowledge unconditionally.
  # Gitaly rejects the push when this returns false (prereceive.go).
  def pre_receive
    render json: { reference_counter_increased: true }
  end

  # POST /api/v1/internal/post_receive
  # Same as pre_receive: no reference counter in gitskiff. Push events are
  # delivered by pushguard's post-receive hook, not through this endpoint.
  def post_receive
    render json: { reference_counter_decreased: true, messages: [] }
  end

  private

  # gl_repository is "repo-<id>" or "wiki_space-<id>" (see
  # StoragesAndDiskPath#gl_repository / WikiSpace#gl_repository).
  def find_subject(gl_repository)
    type, id = gl_repository.to_s.split('-')
    case type
    when 'repo'       then Repo.find_by(id:)
    when 'wiki_space' then WikiSpace.find_by(id:)
    end
  end

  # changes is newline-separated "<oldrev> <newrev> <refname>". Returns
  # short branch and tag names. Deletions are included on purpose — this
  # matches pushguard's HookContext#Branches(), and protected/readonly
  # branch rules must also block branch deletion.
  def parse_changes(changes)
    branches = []
    tags = []

    changes.to_s.each_line do |line|
      _oldrev, _newrev, refname = line.strip.split(' ', 3)
      next if refname.blank?

      if refname.start_with?(BRANCH_PREFIX)
        branches << refname.delete_prefix(BRANCH_PREFIX)
      elsif refname.start_with?(TAG_PREFIX)
        tags << refname.delete_prefix(TAG_PREFIX)
      end
    end

    [ branches, tags ]
  end
end
