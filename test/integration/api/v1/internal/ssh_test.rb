# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'

# The SSH-side /api/v1/internal endpoints git-gate calls to resolve a key
# (authorized_keys / discover / verbose / discover_key), a user (validate)
# and a repository path (route), plus the HMAC signature gate in front of
# them. The repo deploy-key endpoints are user-facing (token auth) and are
# covered at the end.
class ApiInternalSshIntegrationTest < IntegrationTests::TestCase
  def ssh_user = @ssh_user ||= IntegrationTests::Fixtures.create_user('itest-ssh')

  def ssh_team
    @ssh_team ||= IntegrationTests::Fixtures.create_team(
      'itest-ssh-team', members: { ssh_user => TeamRole::DEVELOPER }
    )
  end

  def ssh_repo
    @ssh_repo ||= IntegrationTests::Fixtures.create_repo(ssh_team, path: 'itest-ssh-repo', user: ssh_user)
  end

  def user_key
    @user_key ||= ssh_user.keys.create!(title: 'itest ssh key', key: generated_public_key('itest-ssh-user'))
  end

  def deploy_key
    @deploy_key ||= DeployKey.create!(title: 'itest ssh deploy key', key: generated_public_key('itest-ssh-deploy'),
                                      user_id: ssh_user.id).tap { |key| ssh_repo.repo_key_refs.create!(deploy_key: key) }
  end

  def generated_public_key(comment)
    Dir.mktmpdir('gitskiff-itest-ssh-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', comment, '-f', private_key)
      raise "ssh-keygen failed: #{err}" unless status.success?

      File.read("#{private_key}.pub").strip
    end
  end

  def signature_headers(method, path, raw, timestamp: Time.current.to_i.to_s, nonce: SecureRandom.hex(16),
                        secret: Settings.gitskiff.internal_token)
    signature = Gitskiff::Auth::InternalSigner.compute_signature(secret, method:, path:, timestamp:, nonce:, body: raw)
    { 'X-Internal-Timestamp' => timestamp, 'X-Internal-Nonce' => nonce, 'X-Internal-Signature' => signature }
  end

  # The signature covers the request target, query string included
  def signed_get(path, params = {}, **)
    target = params.empty? ? path : "#{path}?#{params.to_query}"
    get target, headers: signature_headers('GET', target, '', **)
  end

  def signed_post(path, body)
    raw = body.to_json
    post path, params: raw, headers: signature_headers('POST', path, raw).merge('Content-Type' => 'application/json')
  end

  def json = JSON.parse(response.body)

  # --- key lookup -------------------------------------------------------------

  def test_authorized_keys_resolves_user_and_deploy_keys_by_fingerprint
    signed_get '/api/v1/internal/authorized_keys', { fingerprint: user_key.sha256_fingerprint_with_prefix }
    assert_response :success
    assert_equal({ 'key' => user_key.key, 'id' => user_key.id, 'type' => 0, 'uid' => ssh_user.id,
                   'name' => ssh_user.name, 'username' => ssh_user.username }, json)

    # The SHA256: prefix is optional
    signed_get '/api/v1/internal/authorized_keys', { fingerprint: deploy_key.sha256_fingerprint }
    assert_response :success
    assert_equal({ 'key' => deploy_key.key, 'id' => deploy_key.id, 'type' => 1 }, json)

    signed_get '/api/v1/internal/authorized_keys', { fingerprint: "SHA256:#{SecureRandom.alphanumeric(43)}" }
    assert_response :not_found
    assert_equal '404 not found!', json['message']

    signed_get '/api/v1/internal/authorized_keys'
    assert_response :not_found
    assert_equal 'Authorization request format is incorrect. miss fingerprint', json['message']
  end

  def test_discover_and_verbose_describe_the_key_owner
    signed_get '/api/v1/internal/discover', { key_id: user_key.id }
    assert_response :success
    assert_equal({ 'name' => ssh_user.name, 'username' => ssh_user.username }, json)

    signed_get '/api/v1/internal/discover', { kid: deploy_key.id }
    assert_response :success
    assert_equal({}, json, 'deploy keys have no user')

    signed_get '/api/v1/internal/verbose', { kid: user_key.id }
    assert_response :success
    assert_equal({ 'deploykey' => false, 'name' => ssh_user.name }, json)

    signed_get '/api/v1/internal/verbose', { key_id: deploy_key.id }
    assert_response :success
    assert_equal({ 'deploykey' => true }, json)

    signed_get '/api/v1/internal/discover', { key_id: 0 }
    assert_response :not_found
    signed_get '/api/v1/internal/verbose', { key_id: 0 }
    assert_response :not_found
  end

  def test_discover_key_by_fingerprint_or_key_content
    signed_post '/api/v1/internal/discover_key', { fingerprint: user_key.sha256_fingerprint_with_prefix }
    assert_response :success
    assert_equal [ user_key.id, 'itest ssh key', user_key.key ], json.values_at('id', 'title', 'key')

    signed_post '/api/v1/internal/discover_key', { fingerprint: user_key.sha256_fingerprint }
    assert_response :not_found, 'the fingerprint must carry the SHA256: prefix'

    type, content = user_key.key.split
    signed_post '/api/v1/internal/discover_key', { key: "#{type} #{content}" }
    assert_response :success
    assert_equal user_key.id, json['id']

    signed_post '/api/v1/internal/discover_key', { key: "#{type} #{content[0..-5]}" }
    assert_response :not_found, 'a key prefix alone does not match'

    signed_post '/api/v1/internal/discover_key', { key: type }
    assert_response :not_found
  end

  # Key lookups don't look at the owner's state: a blocked user's key still
  # resolves, and access is refused by the authorization step that follows
  # (with a clear message); validate/users reports the user as not active
  def test_blocked_user_key_still_resolves_but_access_is_refused
    signed_post '/api/v1/internal/authorize/access', {
      pwn: ssh_repo.path_with_namespace, action: 'download_code', kid: user_key.id, src: '127.0.0.1'
    }
    assert_response :success

    ssh_user.block!
    signed_get '/api/v1/internal/authorized_keys', { fingerprint: user_key.sha256_fingerprint_with_prefix }
    assert_response :success
    assert_equal ssh_user.id, json['uid']

    signed_get "/api/v1/internal/validate/users/#{ssh_user.id}"
    assert_response :success
    assert_equal({ 'result' => 3, 'message' => 'User is not active' }, json)

    signed_post '/api/v1/internal/authorize/access', {
      pwn: ssh_repo.path_with_namespace, action: 'download_code', kid: user_key.id, src: '127.0.0.1'
    }
    assert_response :forbidden
    assert_match(/blocked/, json['message'])
  ensure
    ssh_user.activate! if ssh_user.blocked?
  end

  # --- users and routes ---------------------------------------------------------

  def test_validate_user_and_check
    signed_get "/api/v1/internal/validate/users/#{ssh_user.id}"
    assert_response :success
    assert_equal({ 'result' => 0, 'username' => ssh_user.username, 'email' => ssh_user.email }, json)

    signed_get '/api/v1/internal/validate/users/0'
    assert_response :success
    assert_equal({ 'result' => 2, 'message' => 'User not found' }, json)

    signed_get '/api/v1/internal/check'
    assert_response :success
    assert_equal({ 'api_version' => 'v1', 'gitskiff_rev' => Gitskiff::REVISION }, json)
  end

  # POST /api/v1/internal/codes depends on the removed Code model / gist
  # feature (see app/controllers/api/v1/internal/misc_controller.rb) and is
  # intentionally stubbed out with a 501 until it gets a real redesign.
  def test_codes_endpoint_is_not_implemented
    signed_post '/api/v1/internal/codes', {}
    assert_response :not_implemented
    assert_equal 'Not implemented', json['message']
  end

  def test_route_resolves_current_and_renamed_paths
    repo = IntegrationTests::Fixtures.create_repo(ssh_team, path: 'itest-ssh-route', user: ssh_user)
    old_pwn = repo.path_with_namespace

    signed_get "/api/v1/internal/route/#{old_pwn}"
    assert_response :success
    assert_equal repo.id, json['rid']
    assert_equal 0, json['result']
    assert_equal "R#{repo.id}", json['rimeid']
    assert_equal File.join(Gitskiff.config.gitskiff.repos_path, "#{repo.disk_path}.git"), json['path']

    signed_get "/api/v1/internal/route/#{ssh_team.path}/itest-ssh-missing-#{SecureRandom.hex(3)}"
    assert_response :not_found

    repo.update!(path: "#{repo.path}-renamed")
    signed_get "/api/v1/internal/route/#{repo.reload.path_with_namespace}"
    assert_response :success
    assert_equal repo.id, json['rid']

    # The old path still routes to the renamed repository (path history)
    signed_get "/api/v1/internal/route/#{old_pwn}"
    assert_response :success
    assert_equal repo.id, json['rid']
  end

  # --- signature gate ---------------------------------------------------------

  def test_requests_without_a_valid_signature_are_refused
    path = "/api/v1/internal/validate/users/#{ssh_user.id}"

    get path
    assert_response :forbidden
    assert_equal 'Missing signature headers', json['message']

    get path, headers: signature_headers('GET', path, '', secret: 'not-the-internal-token')
    assert_response :forbidden
    assert_equal 'Bad signature', json['message']

    get path, headers: signature_headers('GET', '/api/v1/internal/check', '')
    assert_response :forbidden
    assert_equal 'Bad signature', json['message'], 'a signature is bound to its path'

    query = "/api/v1/internal/authorized_keys?fingerprint=#{user_key.sha256_fingerprint_with_prefix}"
    get "#{query}x", headers: signature_headers('GET', query, '')
    assert_response :forbidden
    assert_equal 'Bad signature', json['message'], 'and to its query string'
    get '/api/v1/internal/authorized_keys', headers: signature_headers('GET', query, '')
    assert_equal 'Bad signature', json['message'], 'a dropped query fails too'

    get path, headers: signature_headers('GET', path, '', timestamp: 10.minutes.ago.to_i.to_s)
    assert_response :forbidden
    assert_equal 'Timestamp out of range', json['message']

    headers = signature_headers('GET', path, '')
    get(path, headers:)
    assert_response :success
    get(path, headers:)
    assert_response :forbidden
    assert_equal 'Nonce already used', json['message']
  end

  def test_personal_access_tokens_are_not_accepted
    token = token_for(ssh_user)

    get '/api/v1/internal/authorized_keys', params: { fingerprint: user_key.sha256_fingerprint_with_prefix },
                                         headers: { 'Authorization' => "Bearer #{token}" }
    assert_response :forbidden
    assert_equal 'Missing signature headers', json['message']

    post '/api/v1/internal/authorize/access', params: { pwn: ssh_repo.path_with_namespace, action: 'download_code',
                                                     username: ssh_user.username, password: token }.to_json,
                                           headers: { 'Content-Type' => 'application/json',
                                                      'Authorization' => "Bearer #{token}", 'PRIVATE-TOKEN' => token }
    assert_response :forbidden
    assert_equal 'Missing signature headers', json['message']
  end

  # --- repo deploy keys ---------------------------------------------------------

  # Deploy keys are managed in the repo settings (settings_web_test.rb); the
  # internal API has no user-facing deploy-key endpoints
  def test_no_repo_deploy_key_endpoints
    get "/api/v1/internal/repos/#{ssh_repo.id}/keys", headers: { 'Authorization' => "Bearer #{token_for(ssh_user)}" }
    assert_response :not_found
  end
end
