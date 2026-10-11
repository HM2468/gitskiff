# frozen_string_literal: true

require 'test_helper'

# What an AI agent does before and during its first connection: discover the
# authorization server, register itself (RFC 7591) and request a token bound
# to a resource (RFC 8707).
class OauthDiscoveryTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  REDIRECT_URI = 'http://127.0.0.1:33418/callback'
  # Literal paths: route helpers are not defined before the first request
  REGISTER_PATH  = '/oauth/register'
  AUTHORIZE_PATH = '/oauth/authorize'

  def user = @user ||= fixture_user

  setup do
    user.confirm unless user.confirmed?
    @verifier  = SecureRandom.urlsafe_base64(48)
    @challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(@verifier), padding: false)
  end

  def register(**metadata)
    post REGISTER_PATH, params: { redirect_uris: [ REDIRECT_URI ], client_name: 'Claude Code' }.merge(metadata), as: :json
    response.parsed_body
  end

  def redirect_query
    assert response.location.to_s.start_with?(REDIRECT_URI), "redirected to #{response.location}"
    Rack::Utils.parse_query(URI.parse(response.location).query)
  end

  # Authorization code + PKCE for a registered client, optionally for a resource
  def token_for(client_id, resource: nil)
    sign_in user
    params = { client_id:, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'user:read',
               code_challenge: @challenge, code_challenge_method: 'S256', resource: }.compact
    post(AUTHORIZE_PATH, params:)
    code = redirect_query.fetch('code')
    sign_out user

    post '/oauth/token', params: { grant_type: 'authorization_code', code:, client_id:, redirect_uri: REDIRECT_URI,
                                   code_verifier: @verifier, resource: }.compact
    assert_response :success
    response.parsed_body
  end

  def api_status(token)
    get '/api/v2/user', headers: { 'Authorization' => "Bearer #{token}" }
    response.status
  end

  test 'publishes authorization server metadata' do
    get '/.well-known/oauth-authorization-server'

    assert_response :success
    body = response.parsed_body
    assert_equal Settings.gitskiff.url, body['issuer']
    assert_equal "#{Settings.gitskiff.url}/oauth/register", body['registration_endpoint']
    assert_equal %w[S256], body['code_challenge_methods_supported']
    assert_includes body['scopes_supported'], 'repo:write'
    assert_includes body['token_endpoint_auth_methods_supported'], 'none'
  end

  test 'points unauthenticated API calls at the protected resource metadata' do
    get '/api/v2/user'

    assert_response :unauthorized
    assert_includes response.headers['WWW-Authenticate'], %(resource_metadata="#{OauthResources.api_metadata_url}")

    get '/.well-known/oauth-protected-resource/api/v2'
    assert_response :success
    assert_equal OauthResources.api, response.parsed_body['resource']
    assert_equal [ Settings.gitskiff.url ], response.parsed_body['authorization_servers']
  end

  test 'registers a public client' do
    body = register(scope: 'user:read repo:read')

    assert_response :created
    app = OauthApplication.find_by!(uid: body['client_id'])
    assert app.dynamically_registered?
    assert_not app.confidential?
    assert_nil app.user_id
    assert_equal 'none', body['token_endpoint_auth_method']
    assert_equal [ REDIRECT_URI ], body['redirect_uris']
    assert_equal 'user:read repo:read', body['scope']
    assert_nil body['client_secret']
  end

  test 'accepts https and native app redirect URIs' do
    register(redirect_uris: [ 'https://vscode.dev/redirect', 'cursor://anysphere.cursor-mcp/oauth/callback' ])

    assert_response :created
  end

  test 'rejects unsafe redirect URIs' do
    [ 'http://agent.example.com/callback', 'javascript:alert(1)', 'https://agent.example.com/cb#frag', 'not a uri' ].each do |uri|
      body = register(redirect_uris: [ uri ])

      assert_response :bad_request
      assert_equal 'invalid_redirect_uri', body['error'], uri
    end
  end

  test 'rejects confidential clients, other grant types and unknown scopes' do
    [ { token_endpoint_auth_method: 'client_secret_basic' }, { grant_types: %w[client_credentials] },
      { response_types: %w[token] }, { scope: 'admin:write' } ].each do |metadata|
      body = register(**metadata)

      assert_response :bad_request
      assert_equal 'invalid_client_metadata', body['error'], metadata.inspect
    end
  end

  test 'strips markup from the client name' do
    body = register(client_name: "[Evil](https://x.test) <b>Agent</b>\n#{'x' * 100}")

    assert_response :created
    assert_no_match(/[\[\]<>\n]/, body['client_name'])
    assert body['client_name'].start_with?('Evil(httpsx.test) bAgentb')
    assert_operator body['client_name'].size, :<=, OauthRegistrationsController::MAX_NAME_LENGTH
  end

  test 'warns about self-registered clients on the consent page' do
    client_id = register['client_id']
    sign_in user
    get AUTHORIZE_PATH, params: { client_id:, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'user:read',
                                  code_challenge: @challenge, code_challenge_method: 'S256', resource: OauthResources.mcp }

    assert_response :success
    assert_select 'p', text: I18n.t('oauth.authorize.unverified_hint')
    assert_select "input[name='resource'][value='#{OauthResources.mcp}']", count: 2
  end

  test 'binds tokens to the requested resource' do
    client_id = register['client_id']

    mcp = token_for(client_id, resource: OauthResources.mcp)
    assert_equal OauthResources.mcp, OauthAccessToken.authenticate(mcp['access_token']).resource
    assert_equal 401, api_status(mcp['access_token'])
    assert_equal GitApi::BaseService::OAUTH_TOKEN_INCORRECT,
                 GitApi::AccessService.new("#{user.username}/none.git", username: user.username,
                                           passwd: mcp['access_token'], action: :download_code).call[:message]

    post '/oauth/token', params: { grant_type: 'refresh_token', refresh_token: mcp['refresh_token'], client_id: }
    assert_equal OauthResources.mcp, OauthAccessToken.authenticate(response.parsed_body['access_token']).resource

    assert_equal 200, api_status(token_for(client_id)['access_token'])
    assert_equal 200, api_status(token_for(client_id, resource: OauthResources.api)['access_token'])
  end

  test 'rejects authorization requests for an unknown resource' do
    client_id = register['client_id']
    sign_in user
    post AUTHORIZE_PATH, params: { client_id:, redirect_uri: REDIRECT_URI, response_type: 'code', scope: 'user:read',
                                   code_challenge: @challenge, code_challenge_method: 'S256',
                                   resource: 'https://elsewhere.example.com/mcp' }

    assert_equal 'invalid_target', redirect_query['error']
  end
end
