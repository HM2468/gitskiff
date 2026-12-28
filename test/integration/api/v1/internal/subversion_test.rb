# frozen_string_literal: true

require 'test_helper'

# Subversion gateway endpoints of the HMAC-signed internal API:
#   POST /api/v1/internal/authorize/subversion     — who may access a repo over svn
#   GET  /api/v1/internal/subversion/route/*owner/:repo — where the repo lives
# No gateway in golang/ calls them yet; the cases pin the Rails contract.
class ApiInternalSubversionTest < IntegrationTests::TestCase
  shared_fixture(:owner) { IntegrationTests::Fixtures.create_user('itest-svn-owner') }
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(owner, path: 'itest-svn', user: owner)
  end

  def sign(method, path, raw)
    timestamp = Time.current.to_i.to_s
    nonce = SecureRandom.hex(16)
    signature = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token, method:, path:, timestamp:, nonce:, body: raw
    )
    { 'X-Internal-Timestamp' => timestamp, 'X-Internal-Nonce' => nonce, 'X-Internal-Signature' => signature }
  end

  def authorize(signed: true, **body)
    path = '/api/v1/internal/authorize/subversion'
    raw = body.to_json
    headers = { 'Content-Type' => 'application/json' }
    headers.merge!(sign('POST', path, raw)) if signed
    post path, headers:, params: raw
    JSON.parse(response.body)
  end

  def route(pwn)
    path = "/api/v1/internal/subversion/route/#{pwn}"
    get path, headers: sign('GET', path, '')
    JSON.parse(response.body)
  end

  def test_owner_by_password_gets_a_writable_location
    body = authorize(pwn: repo.path_with_namespace, username: owner.username, password: User::INITIAL_PASSWORD)

    assert_response :success
    assert_equal GitApi::BaseService::STATUS_SUCCESS, body['result']
    assert_equal [ repo.id, owner.id ], [ body['rid'], body['uid'] ]
    assert_equal repo.storages, body['address']
    assert body['path'].end_with?("#{repo.disk_path}.git"), body['path']
    assert_equal "R#{repo.id}", body['rimeid']
    assert body['writable']
  end

  def test_user_id_and_email_login_are_accepted
    body = authorize(pwn: repo.path_with_namespace, uid: owner.id)
    assert_response :success
    assert_equal owner.id, body['uid']

    body = authorize(pwn: repo.path_with_namespace, username: owner.email, password: User::INITIAL_PASSWORD)
    assert_response :success
    assert_equal owner.id, body['uid']
  end

  def test_denied_requests
    body = authorize(pwn: repo.path_with_namespace, username: owner.username, password: 'wrong-password')
    assert_response :forbidden
    assert_equal GitApi::BaseService::MSG_USER_INCORRECT, body['message']

    outsider = IntegrationTests::Fixtures.create_user('itest-svn-outsider')
    authorize(pwn: repo.path_with_namespace, uid: outsider.id)
    assert_response :forbidden

    body = authorize(pwn: 'missing-itest/missing-itest', uid: owner.id)
    assert_response :forbidden
    assert_equal GitApi::BaseService::MSG_REPO_NOT_FOUND, body['message']

    body = authorize(pwn: repo.path_with_namespace, uid: 0)
    assert_response :forbidden
    assert_equal GitApi::BaseService::MSG_INVALID_USER, body['message']
  end

  def test_blocked_user_is_denied
    blocked = IntegrationTests::Fixtures.create_user('itest-svn-blocked')
    blocked.block!

    body = authorize(pwn: repo.path_with_namespace, uid: blocked.id)
    assert_response :forbidden
    assert_equal GitApi::BaseService::MSG_USER_BLOCKED, body['message']
  end

  def test_unsigned_request_is_rejected
    authorize(signed: false, pwn: repo.path_with_namespace, uid: owner.id)
    assert_response :forbidden
  end

  def test_route_resolves_the_storage_location
    body = route(repo.path_with_namespace)
    assert_response :success
    assert_equal({ 'host' => repo.storages, 'rid' => repo.id, 'rimeid' => "R#{repo.id}" },
                 body.slice('host', 'rid', 'rimeid'))
    assert body['path'].end_with?("#{repo.disk_path}.git"), body['path']

    body = route('missing-itest/missing-itest')
    assert_response :forbidden
    assert_equal GitApi::BaseService::MSG_REPO_NOT_FOUND, body['message']
  end
end
