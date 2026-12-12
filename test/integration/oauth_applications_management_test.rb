# frozen_string_literal: true

require 'test_helper'

# OAuth applications management on the Web (/:username/settings/
# oauth_applications): create (with one-time client secret reveal), edit,
# secret rotation (revokes every token and grant) and delete, plus owner
# isolation. Follows OauthAuthorizationFlowTest: in-process requests, no
# gitaly needed; only the create-with-logo cases touch MinIO and are guarded.
class OauthApplicationsManagementTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  REDIRECT_URI = 'http://127.0.0.1:33418/callback'
  AUTHORIZE_PATH = '/oauth/authorize'
  TOKEN_PATH = '/oauth/token'

  # 1x1 PNG (AccountProfileIntegrationTest)
  PNG = [ '89504e470d0a1a0a0000000d4948445200000001000000010806000000' \
          '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082' ].pack('H*')

  def user = @user ||= IntegrationTests::Fixtures.alice

  def settings_path(rest = nil) = "/#{user.username}/settings#{"/#{rest}" if rest}"

  test 'legacy OAuth applications URL redirects to the merged settings page' do
    sign_in user

    get settings_path('oauth_applications')

    assert_redirected_to settings_path('applications')
  end

  # Cases uploading a logo need the throwaway MinIO of the test stack
  def require_minio
    endpoint = Gitskiff.config.minio['endpoint'].to_s
    uri = URI.parse(endpoint)
    TCPSocket.new(uri.host, uri.port).close
  rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL, SocketError
    skip "MinIO is not reachable at #{endpoint} — start the test stack with bin/test"
  end

  def png_upload
    Tempfile.create([ 'itest-app-logo', '.png' ]) do |file|
      file.binmode
      file.write(PNG)
      file.rewind
      yield Rack::Test::UploadedFile.new(file.path, 'image/png', true, original_filename: 'logo.png')
    end
  end

  def create_params(**overrides)
    {
      oauth_application: {
        name: 'Release automation',
        description: 'itest app',
        site_url: 'https://release.example.com',
        redirect_uri: "https://release.example.com/callback #{REDIRECT_URI}",
        scopes: { 'user' => 'read', 'repo' => 'write' }
      }
    }.deep_merge(oauth_application: overrides)
  end

  # A persisted first-party application without going through the upload flow
  def owned_application(owner = user, **attrs)
    OauthApplication.create!({
      name: 'itest owned app', description: '', site_url: 'https://owned.example.com',
      redirect_uri: REDIRECT_URI, scopes: 'user:read', confidential: true, user: owner,
      logo: '/images/test.png'
    }.merge(attrs))
  end

  def exchange_params(app, code, secret)
    { grant_type: 'authorization_code', code:, client_id: app.uid, client_secret: secret,
      redirect_uri: REDIRECT_URI, code_verifier: @verifier }
  end

  def mint_token(app)
    @verifier  = SecureRandom.urlsafe_base64(48)
    @challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(@verifier), padding: false)
    sign_in user
    post AUTHORIZE_PATH, params: { client_id: app.uid, redirect_uri: REDIRECT_URI, response_type: 'code',
                                   scope: 'user:read', code_challenge: @challenge, code_challenge_method: 'S256' }
    code = Rack::Utils.parse_query(URI.parse(response.location).query).fetch('code')
    post TOKEN_PATH, params: exchange_params(app, code, app.plaintext_secret)
    response.parsed_body.fetch('access_token')
  end

  # --- list / create ---------------------------------------------------------

  test 'index requires sign in' do
    get settings_path('applications')
    assert_redirected_to '/login'
  end

  test 'create shows the client credentials exactly once' do
    require_minio
    sign_in user

    # Direct upload through the shared-uploader endpoint returns the stored path
    logo_path = nil
    png_upload do |logo|
      post settings_path('oauth_applications/upload_logo'), params: { file: logo }
      assert_response :created
      logo_path = response.parsed_body.fetch('id')
      assert_match %r{\A/images/}, logo_path
    end

    assert_no_difference -> { user.oauth_applications.dynamically_registered.count } do
      assert_difference -> { user.oauth_applications.where(dynamically_registered: false).count }, 1 do
        post settings_path('oauth_applications'), params: create_params(logo: logo_path)
      end
    end
    assert_response :success

    app = user.oauth_applications.where(dynamically_registered: false).order(:id).last
    assert_equal true, app.confidential
    assert_equal "https://release.example.com/callback #{REDIRECT_URI}", app.redirect_uri
    assert_equal 'user:read repo:write', app.scopes.to_s

    # The raw secret exists only in the rendered banner (client id + secret)
    secret = revealed_secret(response.body, app.uid)
    assert secret.present?, 'the volatile raw secret is rendered once after create'
    assert_includes response.body, app.uid

    get settings_path('applications')
    assert_response :success
    assert_not_includes response.body, secret, 'the secret is never shown again'
  end

  test 'create rejects invalid input and re-renders the new page' do
    sign_in user
    get settings_path('oauth_applications/new')
    assert_response :success

    # The direct-upload endpoint rejects non-image content types
    Tempfile.create([ 'itest-app-logo', '.txt' ]) do |file|
      file.binmode
      file.write('not an image')
      file.rewind
      post settings_path('oauth_applications/upload_logo'),
           params: { file: Rack::Test::UploadedFile.new(file.path, 'text/plain', true, original_filename: 'logo.txt') }
      assert_response :unprocessable_entity
      assert response.parsed_body['message'].present?
    end

    assert_no_difference -> { OauthApplication.count } do
      post settings_path('oauth_applications'),
           params: create_params(name: '', logo: 'https://evil.example.com/x.png',
                                 redirect_uri: "javascript:alert(1)\n#{REDIRECT_URI}",
                                 scopes: { 'user' => 'none' })
    end
    assert_response :unprocessable_entity
    assert_select "form[action='#{settings_path('oauth_applications')}']"
    # Field errors are rendered on the page (name / redirect_uri / scopes / logo)
    assert_select 'p.form-error-msg', minimum: 1
  end

  test 'dynamically registered agents are not listed' do
    app = owned_application(dynamically_registered: true)
    sign_in user
    get settings_path('applications')
    assert_response :success
    assert_not_includes response.body, app.uid
  end

  # --- per-user MCP application ---------------------------------------------

  test 'every account gets one edit-only MCP application' do
    fresh = IntegrationTests::Fixtures.create_user('itest-mcp-app')
    apps  = fresh.oauth_applications.mcp
    assert_equal 1, apps.size, 'the User after_create callback makes exactly one'
    app = apps.first
    assert_equal [ OauthApplication::MCP_NAME, OauthApplication::MCP_REDIRECT_URI ],
                 [ app.name, app.redirect_uri.split.first ]
    assert_not app.confidential?, 'public client: no client secret to manage'

    sign_in fresh
    base = "/#{fresh.username}/settings"

    # Credentials live on the AI agents (MCP) page only
    get "#{base}/mcp"
    assert_response :success
    assert_includes response.body, app.uid
    # Scopes are shown read-only (consent-style list), not as an editable matrix
    assert_not_includes response.body, 'oauth_application[scopes]'
    assert_includes response.body, I18n.t('profiles.access_tokens.resources.user')

    get "#{base}/applications"
    assert_response :success
    assert_not_includes response.body, app.uid

    # Editable like any owned application, but destroy is refused
    get "#{base}/oauth_applications/#{app.id}/edit"
    assert_response :success

    delete "#{base}/oauth_applications/#{app.id}"
    assert_redirected_to "#{base}/applications"
    assert_match I18n.t('profiles.oauth_applications.mcp_not_deletable'), flash[:alert]
    assert OauthApplication.exists?(app.id)

    # Scope changes go through the standard edit form
    put "#{base}/oauth_applications/#{app.id}",
        params: { oauth_application: { name: OauthApplication::MCP_NAME, description: app.description,
                                       site_url: app.site_url, redirect_uri: OauthApplication::MCP_REDIRECT_URI,
                                       scopes: { 'user' => 'read', 'repo' => 'write' } } }
    assert_redirected_to "#{base}/applications"
    assert_equal 'user:read repo:write', app.reload.scopes.to_s
  end

  # --- edit ------------------------------------------------------------------

  test 'update changes attributes and keeps the logo' do
    app = owned_application
    sign_in user
    put settings_path("oauth_applications/#{app.id}"),
        params: { oauth_application: { name: 'Renamed app', description: 'updated', site_url: 'https://new.example.com',
                                       redirect_uri: "https://new.example.com/cb #{REDIRECT_URI}",
                                       scopes: { 'user' => 'write' } } }
    assert_redirected_to settings_path('applications')

    app.reload
    assert_equal [ 'Renamed app', 'https://new.example.com/cb', 'user:write' ],
                 [ app.name, app.redirect_uri.split.first, app.scopes.to_s ]
    assert_equal '/images/test.png', app.logo
  end

  test 'update failure re-renders the edit page with the submitted values' do
    app = owned_application
    sign_in user
    put settings_path("oauth_applications/#{app.id}"),
        params: { oauth_application: { name: 'Bad app', description: '', site_url: 'https://owned.example.com',
                                       redirect_uri: 'javascript:alert(1)', scopes: { 'user' => 'read' } } }
    assert_response :unprocessable_entity
    assert_select "form[action='#{settings_path("oauth_applications/#{app.id}")}']"
    assert_includes response.body, 'Bad app'
    assert_select 'p.form-error-msg', minimum: 1
  end

  # --- rotate / delete -------------------------------------------------------

  test 'rotate secret invalidates every issued token' do
    app  = owned_application
    token = mint_token(app)
    assert_equal 200, api_status('/api/v2/user', token)

    old_secret = app.plaintext_secret
    old_hashed = app.secret
    sign_in user
    assert_no_difference -> { OauthApplication.count } do
      post settings_path("oauth_applications/#{app.id}/rotate_secret")
    end
    assert_response :success

    # The new secret is revealed once, in the banner next to the client id
    new_secret = revealed_secret(response.body, app.uid)
    assert new_secret.present?
    assert_not_equal old_secret, new_secret
    assert_not_equal old_hashed, app.reload.secret

    assert_nil OauthAccessToken.authenticate(token), 'the old token is revoked'
    assert_equal 401, api_status('/api/v2/user', token)
  end

  test 'delete removes the application and its tokens' do
    app = owned_application
    token = mint_token(app)

    sign_in user
    assert_difference -> { OauthApplication.count }, -1 do
      delete settings_path("oauth_applications/#{app.id}")
    end
    assert_redirected_to settings_path('applications')
    assert_nil OauthAccessToken.authenticate(token)
  end

  # --- isolation -------------------------------------------------------------

  test "another user's application is invisible and untouchable" do
    other = IntegrationTests::Fixtures.create_user('itest-app-other')
    app = owned_application(other)

    sign_in user
    get settings_path('applications')
    assert_not_includes response.body, app.uid

    put settings_path("oauth_applications/#{app.id}"),
        params: { oauth_application: { name: 'Hijacked', description: '', site_url: 'https://owned.example.com',
                                       redirect_uri: REDIRECT_URI, scopes: { 'user' => 'read' } } }
    assert_redirected_to settings_path('applications')
    assert_equal 'itest owned app', app.reload.name

    post settings_path("oauth_applications/#{app.id}/rotate_secret")
    assert_redirected_to settings_path('applications')

    assert_no_difference -> { OauthApplication.count } do
      delete settings_path("oauth_applications/#{app.id}")
    end
    assert app.reload.persisted?
  end

  private

  # The reveal banner and the per-row copy button both render
  # data-clipboard-text-value; the secret is the revealed value that is not
  # the client id
  def revealed_secret(body, uid)
    body.scan(/data-clipboard-text-value="([^"]+)"/).flatten.uniq.then { |values| (values - [ uid ]).first }
  end

  def api_status(path, token)
    get path, headers: { 'Authorization' => "Bearer #{token}" }
    response.status
  end
end
