# frozen_string_literal: true

require 'test_helper'

# Covers /api/v1/internal/{allowed,pre_receive,post_receive} — the endpoints
# gitaly's hook manager calls on every ref update (pushes via gitaly-hooks,
# web operations via UpdaterWithHooks).
class ApiInternalGitalyTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures

  self.use_transactional_tests = true

  setup do
    # Endpoint tests use synthetic OIDs. Real object RPCs are covered by the
    # push validation tests and Git push integration suite.
    @object_requests = []
    requests = @object_requests
    stub_singleton_method(GitalyClient, :call) do |*args, **|
      next [].each if args[2] == :list_refs
      raise "Unexpected RPC #{args[2]}" unless %i[list_blobs list_all_blobs].include?(args[2])
      requests << args[3]
      [].each
    end
  end

  teardown do
    restore_singleton_method(GitalyClient, :call)
  end

  def user = @user ||= fixture_user

  def repo
    @repo ||= Repo.find_by(path: 'gitaly-endpoint-test') || begin
      r = Repo.new(
        name: 'gitaly-endpoint-test',
        path: 'gitaly-endpoint-test',
        namespace_id: user.namespace.id,
        creator_id: user.id,
        visibility: 'private'
      )
      r.save!(validate: false)
      r
    end
  end

  def signed_post(path, body)
    body = body.merge(push_id: SecureRandom.uuid) if path.end_with?('/allowed') && !body.key?(:push_id)
    raw = body.to_json
    timestamp = Time.now.to_i.to_s
    nonce = SecureRandom.hex(16)
    signature = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token,
      method: 'POST', path:, timestamp:, nonce:, body: raw
    )

    post path, params: raw, headers: {
      'Content-Type' => 'application/json',
      'X-Internal-Timestamp' => timestamp,
      'X-Internal-Nonce' => nonce,
      'X-Internal-Signature' => signature
    }
  end

  test 'rejects unsigned requests' do
    post '/api/v1/internal/allowed',
         params: { gl_repository: "repo-#{repo.id}" }.to_json,
         headers: { 'Content-Type' => 'application/json' }
    assert_response :forbidden
  end

  test 'allowed returns status true for a permitted branch push' do
    signed_post '/api/v1/internal/allowed', {
      action: 'git-receive-pack',
      gl_repository: "repo-#{repo.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/feature-x\n",
      protocol: 'web',
      user_id: user.id.to_s
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body['status']
  end

  test 'allowed rejects missing push identity before refs can change' do
    signed_post '/api/v1/internal/allowed', {
      push_id: nil, gl_repository: repo.gl_repository, protocol: 'web', user_id: user.id.to_s,
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/needs-identity\n"
    }
    assert_response :bad_request
    assert_equal false, JSON.parse(response.body)['status']
  end

  test 'allowed returns status false with message for unknown repository' do
    signed_post '/api/v1/internal/allowed', {
      gl_repository: 'repo-0',
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/main\n",
      protocol: 'web',
      user_id: user.id.to_s
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal false, body['status']
    assert_match(/not found/i, body['message'])
  end

  test 'allowed returns status false for unknown user' do
    signed_post '/api/v1/internal/allowed', {
      gl_repository: "repo-#{repo.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/main\n",
      protocol: 'web',
      user_id: '0'
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal false, body['status']
  end

  def protect_frozen_main(merge_permission: 'admins')
    BranchProtectionPolicy.create!(repo:, name: 'protect frozen-main', push_permission: 'no_one',
                                   merge_permission:, created_by_id: user.id).tap do |policy|
      policy.targets.create!(repo:, target_type: 'exact', pattern: 'frozen-main')
    end
  end

  def allow_frozen_main(protocol)
    signed_post '/api/v1/internal/allowed', {
      gl_repository: "repo-#{repo.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/frozen-main\n",
      protocol:,
      user_id: user.id.to_s
    }
    assert_response :success
    JSON.parse(response.body)
  end

  test 'allowed rejects push to a protected branch without permission' do
    protect_frozen_main
    body = allow_frozen_main('http')

    assert_equal false, body['status']
    assert_match(/protected branch/i, body['message'])
  end

  # A merge is a web write to the target branch: MergeService has checked
  # the merge permission, which the push-only rule must not override
  test 'allowed lets a web write to a protected branch pass on the merge permission' do
    protect_frozen_main
    assert repo.branch_protection_policies.last.user_can_merge?(user), 'the repo owner may merge'

    assert_equal true, allow_frozen_main('web')['status']
  end

  test 'allowed rejects a web write to a protected branch without the merge permission' do
    protect_frozen_main(merge_permission: 'selected_users')
    body = allow_frozen_main('web')

    assert_equal false, body['status']
    assert_match(/protected branch/i, body['message'])
  end

  def allowed_body
    { gl_repository: "repo-#{repo.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/topic\n",
      protocol: 'ssh', user_id: user.id.to_s }
  end

  test 'allowed propagates JSON encoded quarantine env and clears it after the request' do
    env = { GIT_OBJECT_DIRECTORY_RELATIVE: 'objects/incoming-test',
            GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE: ['objects'], UNRELATED: 'ignored' }
    signed_post '/api/v1/internal/allowed', allowed_body.merge(env: env.to_json)
    assert_response :success
    assert_equal true, JSON.parse(response.body)['status']
    assert_equal 'objects/incoming-test', @object_requests.fetch(0).repository.git_object_directory
    assert_empty GitObject::HookEnv.all("repo-#{repo.id}")
    signed_post '/api/v1/internal/allowed', allowed_body
    assert_equal '', @object_requests.last.repository.git_object_directory
  end

  test 'allowed rejects oversized blobs through the Gitaly metadata response' do
    stub_singleton_method(GitalyClient, :call) do |*args, **|
      raise "Unexpected RPC #{args[2]}" unless args[2] == :list_blobs
      [Gitaly::ListBlobsResponse.new(blobs: [
        Gitaly::ListBlobsResponse::Blob.new(oid: 'b' * 40, size: 101.megabytes)
      ])].each
    end
    signed_post '/api/v1/internal/allowed', allowed_body
    assert_response :success
    assert_equal false, JSON.parse(response.body)['status']
    assert_match(/maximum file size/, JSON.parse(response.body)['message'])
  end

  test 'allowed validates a repo wiki in its own object database' do
    wiki = WikiSpace.create!(repo:, team: fixture_team, creator: user, name: 'wiki', path: 'allowed-test-wiki')
    env = { GIT_OBJECT_DIRECTORY_RELATIVE: 'objects/incoming-wiki',
            GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE: ['objects'] }
    signed_post '/api/v1/internal/allowed', allowed_body.merge(gl_repository: wiki.gl_repository, env: env.to_json)
    assert_response :success
    assert_equal true, JSON.parse(response.body)['status']
    repository = @object_requests.fetch(0).repository
    assert_equal wiki.gl_repository, repository.gl_repository
    assert_equal "#{wiki.disk_path}.git", repository.relative_path
    assert_equal 'objects/incoming-wiki', repository.git_object_directory
  end

  test 'allowed returns 503 and status false on RPC timeout or failure' do
    [GRPC::DeadlineExceeded, GRPC::Unavailable].each do |error_class|
      stub_singleton_method(GitalyClient, :call) { |*args, **| raise error_class.new('failed') }
      signed_post '/api/v1/internal/allowed', allowed_body
      assert_response :service_unavailable
      assert_equal false, JSON.parse(response.body)['status']
    end
  end

  test 'allowed rejects malformed hook environment or reference changes' do
    [allowed_body.merge(env: 'broken-json'), allowed_body.merge(changes: 'invalid'),
     allowed_body.merge(changes: allowed_body[:changes].to_s * 2)].each do |body|
      signed_post '/api/v1/internal/allowed', body
      assert_response :bad_request
      assert_equal false, JSON.parse(response.body)['status']
    end
  end

  test 'pre_receive acknowledges unconditionally' do
    signed_post '/api/v1/internal/pre_receive', { gl_repository: "repo-#{repo.id}" }

    assert_response :success
    assert_equal true, JSON.parse(response.body)['reference_counter_increased']
  end

  test 'post_receive persists full changes and enqueues one standard job' do
    adapter = ActiveJob::Base.queue_adapter
    push_adapter = Git::PostReceiveJob.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    Git::PostReceiveJob.queue_adapter = ActiveJob::Base.queue_adapter
    receipt = GitPushReceipt.create!(push_id: SecureRandom.uuid, gl_repository: repo.gl_repository)
    signed_post '/api/v1/internal/post_receive', {
      push_id: receipt.push_id,
      gl_repository: "repo-#{repo.id}",
      identifier: "user-#{user.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/main\n"
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body['reference_counter_decreased']
    assert_equal [], body['messages']
    assert_equal 1, receipt.reload.updates.size
    assert_equal 1, ActiveJob::Base.queue_adapter.enqueued_jobs.count { |job| job[:job] == Git::PostReceiveJob }
  ensure
    Git::PostReceiveJob.queue_adapter = push_adapter
    ActiveJob::Base.queue_adapter = adapter
  end

  test 'post_receive returns 503 and retains changes when enqueue fails' do
    receipt = GitPushReceipt.create!(push_id: SecureRandom.uuid, gl_repository: repo.gl_repository)
    stub_singleton_method(Git::PostReceiveJob, :perform_later) { |*| raise IOError, 'queue unavailable' }
    signed_post '/api/v1/internal/post_receive', {
      push_id: receipt.push_id, gl_repository: repo.gl_repository, identifier: "user-#{user.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/main\n"
    }
    assert_response :service_unavailable
    assert_equal false, JSON.parse(response.body)['reference_counter_decreased']
    assert_equal 1, receipt.reload.updates.size
    assert_equal 'pending', receipt.status
    assert_match(/queue unavailable/, receipt.last_error)
  ensure
    restore_singleton_method(Git::PostReceiveJob, :perform_later)
  end
end
