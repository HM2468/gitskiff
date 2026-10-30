# frozen_string_literal: true

require 'test_helper'

# Covers /api/v1/internal/{allowed,pre_receive,post_receive} — the endpoints
# gitaly's hook manager calls on every ref update (pushes via gitaly-hooks,
# web operations via UpdaterWithHooks).
class ApiInternalGitalyTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures

  self.use_transactional_tests = true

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

  test 'allowed rejects push to a protected branch without permission' do
    policy = BranchProtectionPolicy.create!(
      repo:,
      name: 'protect frozen-main',
      push_permission: 'no_one',
      created_by_id: user.id
    )
    policy.targets.create!(repo:, target_type: 'exact', pattern: 'frozen-main')

    signed_post '/api/v1/internal/allowed', {
      gl_repository: "repo-#{repo.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/frozen-main\n",
      protocol: 'web',
      user_id: user.id.to_s
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal false, body['status']
    assert_match(/protected branch/i, body['message'])
  ensure
    policy&.destroy
  end

  test 'pre_receive acknowledges unconditionally' do
    signed_post '/api/v1/internal/pre_receive', { gl_repository: "repo-#{repo.id}" }

    assert_response :success
    assert_equal true, JSON.parse(response.body)['reference_counter_increased']
  end

  test 'post_receive acknowledges unconditionally' do
    signed_post '/api/v1/internal/post_receive', {
      gl_repository: "repo-#{repo.id}",
      identifier: "user-#{user.id}",
      changes: "#{'0' * 40} #{'a' * 40} refs/heads/main\n"
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body['reference_counter_decreased']
    assert_equal [], body['messages']
  end
end
