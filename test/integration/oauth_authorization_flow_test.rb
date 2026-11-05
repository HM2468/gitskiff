# frozen_string_literal: true

require 'test_helper'

# OAuth 2.1 authorization code + PKCE flow end to end: consent page, code,
# token, scoped API v2 access, refresh rotation and revocation from settings.
class OauthAuthorizationFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  REDIRECT_URI = 'http://127.0.0.1:33418/callback'
  # Literal paths: route helpers are not defined before the first request
  AUTHORIZE_PATH = '/oauth/authorize'
  TOKEN_PATH     = '/oauth/token'
  # The seeded demo actor: password User::INITIAL_PASSWORD, pre-confirmed,
  # first-login change cleared (db/seeds/test.rb extras)
  FIXTURE_PASSWORD = User::INITIAL_PASSWORD

  def user = @user ||= IntegrationTests::Fixtures.alice

  setup do
    @client_app = OauthApplication.create!(
      name: 'Test Agent', description: 'OAuth flow test', site_url: 'https://agent.example.com',
      redirect_uri: REDIRECT_URI, scopes: 'user:read ticket:read', confidential: false,
      user:, logo: '/images/test.png'
    )
    @verifier  = SecureRandom.urlsafe_base64(48)
    @challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(@verifier), padding: false)
  end

  def authorize_params(**extra)
    { client_id: @client_app.uid, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'user:read',
      state: 'xyz', code_challenge: @challenge, code_challenge_method: 'S256' }.merge(extra)
  end

  # Query of the redirect back to the client's redirect URI
  def redirect_query
    assert response.location.to_s.start_with?(REDIRECT_URI), "redirected to #{response.location}"
    Rack::Utils.parse_query(URI.parse(response.location).query)
  end

  def obtain_code
    sign_in user
    post AUTHORIZE_PATH, params: authorize_params
    redirect_query.fetch('code')
  end

  def exchange(code, verifier: @verifier)
    post TOKEN_PATH, params: { grant_type: 'authorization_code', code:, client_id: @client_app.uid,
                                     redirect_uri: REDIRECT_URI, code_verifier: verifier }
    response.parsed_body
  end

  def api_status(path, token)
    get path, headers: { 'Authorization' => "Bearer #{token}" }
    response.status
  end

  # Git over HTTP authorization with the token as the Basic Auth password
  def git_access(token, action)
    GitApi::AccessService.new("#{user.username}/none.git", username: user.username, passwd: token, action:).call
  end

  test 'redirects anonymous users to sign in and back' do
    get AUTHORIZE_PATH, params: authorize_params

    assert_redirected_to '/login'
  end

  test 'shows the consent page with the requested permissions' do
    sign_in user
    get AUTHORIZE_PATH, params: authorize_params

    assert_response :success
    assert_select 'h1', text: /Test Agent/
    assert_select "form[action='#{AUTHORIZE_PATH}'] input[name='code_challenge'][value='#{@challenge}']", count: 2
  end

  test 'rejects authorization requests without PKCE' do
    sign_in user
    get AUTHORIZE_PATH, params: authorize_params(code_challenge: nil, code_challenge_method: nil)

    assert_not_equal 200, response.status
  end

  test 'issues a prefixed token that only reaches endpoints within its scopes' do
    body = exchange(obtain_code)
    sign_out user

    assert body['access_token'].start_with?(OauthAccessToken::TOKEN_PREFIX)
    assert body['refresh_token'].present?
    assert_equal 3600, body['expires_in']

    get '/api/v2/user', headers: { 'Authorization' => "Bearer #{body['access_token']}" }
    assert_response :success

    get '/api/v2/user/tickets', headers: { 'Authorization' => "Bearer #{body['access_token']}" }
    assert_response :forbidden
    assert_equal 'insufficient_scope', response.parsed_body.dig('error', 'code')
  end

  test 'stores token secrets hashed' do
    body = exchange(obtain_code)
    token = OauthAccessToken.order(:id).last

    assert_not_equal body['access_token'], token.token
    assert_equal token, OauthAccessToken.authenticate(body['access_token'])
  end

  test 'rejects a code exchange with the wrong verifier' do
    body = exchange(obtain_code, verifier: 'wrong-verifier-wrong-verifier-wrong-verifier')

    assert_response :bad_request
    assert_equal 'invalid_grant', body['error']
  end

  test 'rotates refresh tokens' do
    first = exchange(obtain_code)

    post TOKEN_PATH, params: { grant_type: 'refresh_token', refresh_token: first['refresh_token'], client_id: @client_app.uid }
    second = response.parsed_body

    assert_response :success
    assert_not_equal first['access_token'], second['access_token']
    assert_not_equal first['refresh_token'], second['refresh_token']
  end

  test 'lists the application under settings and revokes it' do
    body = exchange(obtain_code)

    get "/#{user.username}/settings/applications"
    assert_response :success
    assert_select 'p', text: 'Test Agent'

    delete "/#{user.username}/settings/applications/#{@client_app.id}"
    assert_redirected_to "/#{user.username}/settings/applications"
    assert_nil OauthAccessToken.authenticate(body['access_token'])
  end

  # The manual verification steps as one scenario: sign-in round trip, deny,
  # consent with security notice, token exchange, scoped API and git access,
  # refresh rotation, revocation from settings
  test 'walks through the whole authorization lifecycle' do
    skip 'fixture user password differs' unless user.valid_password?(FIXTURE_PASSWORD)
    @client_app.update!(scopes: 'user:read ticket:read repo:read')
    params = authorize_params(scope: 'user:read repo:read')

    get(AUTHORIZE_PATH, params:)
    assert_redirected_to '/login'
    post '/login', params: { user: { email: user.email, password: FIXTURE_PASSWORD } }
    assert_includes response.location, AUTHORIZE_PATH
    follow_redirect!
    assert_response :success
    assert_select 'h1', text: /Test Agent/

    delete(AUTHORIZE_PATH, params:)
    assert_equal 'access_denied', redirect_query['error']

    assert_difference -> { NotifyEvent.where(event_key: 'system.oauth_app_authorized').count }, 1 do
      post AUTHORIZE_PATH, params:
    end
    query = redirect_query
    assert_equal 'xyz', query['state']

    body = exchange(query.fetch('code'))
    token = body['access_token']
    assert token.start_with?(OauthAccessToken::TOKEN_PREFIX)
    assert_equal 3600, body['expires_in']
    sign_out user

    assert_equal 200, api_status('/api/v2/user', token)
    assert_equal 403, api_status('/api/v2/user/tickets', token)

    # Pull passes the token checks (then fails on the missing repo), push needs repo:write
    assert_not_includes [ GitApi::BaseService::OAUTH_TOKEN_MISSING_SCOPE, GitApi::BaseService::OAUTH_TOKEN_INCORRECT ],
                        git_access(token, :download_code)&.dig(:message)
    assert_equal GitApi::BaseService::OAUTH_TOKEN_MISSING_SCOPE, git_access(token, :push_code)[:message]
    assert_equal GitApi::BaseService::OAUTH_TOKEN_INCORRECT, git_access("#{token}x", :download_code)[:message]

    post TOKEN_PATH, params: { grant_type: 'refresh_token', refresh_token: body['refresh_token'], client_id: @client_app.uid }
    assert_response :success
    refreshed = response.parsed_body['access_token']
    assert_not_equal token, refreshed
    assert_equal 200, api_status('/api/v2/user', refreshed)

    sign_in user
    get "/#{user.username}/settings/applications"
    assert_select 'p', text: 'Test Agent'
    delete "/#{user.username}/settings/applications/#{@client_app.id}"
    follow_redirect!
    # The grant is gone from the authorized section; the application itself
    # stays listed once under the user's managed applications
    assert_select 'p', text: 'Test Agent', count: 1
    assert_select "form[action='/#{user.username}/settings/applications/#{@client_app.id}']", count: 0
    sign_out user

    assert_equal 401, api_status('/api/v2/user', refreshed)
  end
end
