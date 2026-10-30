# frozen_string_literal: true

require 'test_helper'

# API v2 accepts API-audience OAuth tokens only. MCP-audience tokens are
# refused, signed or not: the MCP service exchanges them for API tokens first
# (POST /api/v1/internal/oauth/exchange, covered in api/v1/internal/oauth_test.rb).
class Api::V2::McpTokensTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures

  self.use_transactional_tests = true

  PATH = '/api/v2/user'

  def user = @user ||= fixture_user

  def client
    @client ||= OauthApplication.create!(name: 'Agent', description: '', site_url: '', redirect_uri: 'http://127.0.0.1/cb',
                                         confidential: false, dynamically_registered: true)
  end

  def issue(resource: OauthResources.mcp, scopes: 'user:read')
    OauthAccessToken.create!(application: client, resource_owner_id: user.id, expires_in: 3600, scopes:, resource:)
                    .plaintext_token
  end

  def signature_headers
    Gitskiff::Auth::InternalSigner.sign_headers(Settings.gitskiff.internal_token, method: 'GET', path: PATH)
  end

  def call_api(token, headers = {})
    get PATH, headers: { 'Authorization' => "Bearer #{token}" }.merge(headers)
    response.status
  end

  test 'rejects an MCP token' do
    assert_equal 401, call_api(issue)
  end

  test 'rejects an MCP token on a request carrying a valid internal signature' do
    assert_equal 401, call_api(issue, signature_headers)
  end

  test 'accepts API tokens' do
    assert_equal 200, call_api(issue(resource: nil))
    assert_equal 200, call_api(issue(resource: OauthResources.api))
    assert_equal user.username, response.parsed_body['username']
  end
end
