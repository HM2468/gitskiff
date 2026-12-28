# frozen_string_literal: true

require 'test_helper'

# Covers /api/v1/internal/oauth/introspect — how the MCP service validates the
# bearer tokens agents send it — and /api/v1/internal/oauth/exchange, which
# turns them into short-lived API v2 tokens.
class ApiInternalOauthTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures

  self.use_transactional_tests = true

  PATH = '/api/v1/internal/oauth/introspect'
  EXCHANGE_PATH = '/api/v1/internal/oauth/exchange'

  def user = @user ||= fixture_user

  def client
    @client ||= OauthApplication.create!(name: 'Agent', description: '', site_url: '', redirect_uri: 'http://127.0.0.1/cb',
                                         confidential: false, dynamically_registered: true)
  end

  # Returns the raw token value (only the digest is stored)
  def issue(resource: OauthResources.mcp, **attrs)
    token = OauthAccessToken.create!(application: client, resource_owner_id: user.id, expires_in: 3600,
                                     scopes: 'user:read repo:read', resource:, **attrs)
    token.plaintext_token
  end

  def introspect(body) = signed_post(PATH, body)

  def exchange(body) = signed_post(EXCHANGE_PATH, body)

  def signed_post(path, body)
    raw = body.to_json
    timestamp = Time.current.to_i.to_s
    nonce = SecureRandom.hex(16)
    signature = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token, method: 'POST', path:, timestamp:, nonce:, body: raw
    )

    post path, params: raw, headers: {
      'Content-Type' => 'application/json',
      'X-Internal-Timestamp' => timestamp,
      'X-Internal-Nonce' => nonce,
      'X-Internal-Signature' => signature
    }
    response.parsed_body
  end

  test 'rejects unsigned requests' do
    post PATH, params: { token: issue }.to_json, headers: { 'Content-Type' => 'application/json' }

    assert_response :forbidden
  end

  test 'describes an active token' do
    body = introspect(token: issue, resource: OauthResources.mcp)

    assert_response :success
    token = OauthAccessToken.last
    assert_equal({ 'active' => true, 'token_type' => 'Bearer', 'sub' => user.id.to_s, 'user_id' => user.id,
                   'username' => user.username, 'scope' => 'user:read repo:read', 'client_id' => client.uid,
                   'aud' => OauthResources.mcp, 'iat' => token.created_at.to_i,
                   'exp' => (token.created_at + 3600).to_i }, body)
    assert_not_nil token.reload.last_used_at
  end

  test 'reports API tokens with the API audience' do
    body = introspect(token: issue(resource: nil))

    assert body['active']
    assert_equal OauthResources.api, body['aud']
  end

  test 'reports unusable tokens as inactive' do
    raws = {
      unknown: 'gso_unknown',
      expired: issue(created_at: 2.hours.ago),
      revoked: issue(revoked_at: 1.minute.ago),
      other_audience: issue(resource: nil)
    }

    raws.each do |name, raw|
      body = introspect(token: raw, resource: OauthResources.mcp)

      assert_response :success
      assert_equal({ 'active' => false }, body, name)
    end
  end

  test 'reports tokens of blocked users as inactive' do
    raw = issue
    user.update_column(:state, 'blocked')

    assert_equal({ 'active' => false }, introspect(token: raw))
  end

  test 'requires a token' do
    introspect(resource: OauthResources.mcp)

    assert_response :bad_request
  end

  # --- exchange ---------------------------------------------------------------

  test 'exchanges an MCP token for a short-lived API token' do
    subject = issue
    body = exchange(subject_token: subject)

    assert_response :success
    assert_equal 'Bearer', body['token_type']
    assert_equal 'urn:ietf:params:oauth:token-type:access_token', body['issued_token_type']
    assert_equal 'user:read repo:read', body['scope']
    assert_equal 300, body['expires_in']

    token = OauthAccessToken.authenticate(body['access_token'])
    assert token.for_api?
    assert_equal [ client.id, user.id ], [ token.application_id, token.resource_owner_id ]
    assert_nil token.refresh_token
    assert_not_nil OauthAccessToken.authenticate(subject).last_used_at

    get '/api/v2/user', headers: { 'Authorization' => "Bearer #{body['access_token']}" }
    assert_response :success
    assert_equal user.username, response.parsed_body['username']
  end

  test 'caps the exchanged lifetime at the subject token expiry' do
    body = exchange(subject_token: issue(created_at: 3540.seconds.ago))

    assert_response :success
    assert_operator body['expires_in'], :<=, 60
  end

  test 'refuses to exchange unusable or non-MCP tokens' do
    raws = {
      unknown: 'gso_unknown',
      expired: issue(created_at: 2.hours.ago),
      revoked: issue(revoked_at: 1.minute.ago),
      api_token: issue(resource: nil)
    }

    raws.each do |name, raw|
      body = exchange(subject_token: raw)

      assert_response :bad_request
      assert_equal({ 'error' => 'invalid_grant' }, body, name)
    end
  end

  test 'refuses to exchange tokens of blocked users' do
    raw = issue
    user.update_column(:state, 'blocked')

    exchange(subject_token: raw)
    assert_response :bad_request
  end

  test 'requires a signed request to exchange' do
    post EXCHANGE_PATH, params: { subject_token: issue }.to_json, headers: { 'Content-Type' => 'application/json' }

    assert_response :forbidden
  end
end
