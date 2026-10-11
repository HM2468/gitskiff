# frozen_string_literal: true

require 'test_helper'

# OAuth 2.1 authorization code + PKCE flow end to end: consent page, code,
# token, scoped API v2 access, refresh rotation and revocation from settings.
class OauthAuthorizationFlowTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  REDIRECT_URI = 'http://127.0.0.1:33418/callback'
  # Literal paths: route helpers are not defined before the first request
  AUTHORIZE_PATH = '/oauth/authorize'
  TOKEN_PATH     = '/oauth/token'

  def user = @user ||= fixture_user

  setup do
    # Devise confirmable: a freshly created fixture user cannot sign in yet
    user.confirm unless user.confirmed?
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

  def obtain_code
    sign_in user
    post AUTHORIZE_PATH, params: authorize_params
    location = URI.parse(response.location)
    assert location.to_s.start_with?(REDIRECT_URI), "redirected to #{location}"
    Rack::Utils.parse_query(location.query).fetch('code')
  end

  def exchange(code, verifier: @verifier)
    post TOKEN_PATH, params: { grant_type: 'authorization_code', code:, client_id: @client_app.uid,
                                     redirect_uri: REDIRECT_URI, code_verifier: verifier }
    response.parsed_body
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
end
