# frozen_string_literal: true

require 'test_helper'

# No page opens without signing in, whatever the settings say; a public
# repository is public to the instance's signed-in users. The
# anonymous_git_access system setting (Repo#public_to?) only decides whether
# git clients without credentials — anonymous HTTP pulls, deploy keys, raw
# files — may pull public repositories. Rewrites a system_settings row, so
# it runs in the settings stage.
class AnonymousGitAccessIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:stranger) { IntegrationTests::Fixtures.create_user('itest-anon-stranger') }
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-anon-team') }
  shared_fixture(:public_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'itest-anon-public', visibility: 'public', user: administrator)
  end
  shared_fixture(:private_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'itest-anon-private', user: administrator)
  end

  teardown { set_anonymous_git_access(nil) }

  # nil restores the settings.yml default (an empty stored value)
  def set_anonymous_git_access(enabled)
    value = enabled.nil? ? {} : { 'enabled' => enabled }
    SystemSetting.find_or_create_by!(key: 'anonymous_git_access').update!(value:)
    SystemSetting.reset_cache
  end

  def signed_post(path, body)
    raw = body.to_json
    timestamp = Time.current.to_i.to_s
    nonce = SecureRandom.hex(16)
    signature = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token, method: 'POST', path:, timestamp:, nonce:, body: raw
    )
    post path, params: raw, headers: { 'Content-Type' => 'application/json', 'X-Internal-Timestamp' => timestamp,
                                       'X-Internal-Nonce' => nonce, 'X-Internal-Signature' => signature }
  end

  # The raw authorization the HTTP gate asks for a request without credentials
  def anonymous_raw(repo)
    signed_post '/api/v1/internal/authorize/raw', {
      pwn: repo.path_with_namespace, action: 'download_repo_raw', ref_with_path: "#{repo.default_branch}/README.md"
    }
    JSON.parse(response.body)
  end

  def assert_sign_in_required(path)
    get path
    assert_redirected_to new_user_session_path, "#{path} needs signing in"
  end

  def test_the_default_comes_from_settings_yml
    set_anonymous_git_access(nil)
    assert_equal Settings.gitskiff.anonymous_git_access_enabled, SystemSetting.enabled?(:anonymous_git_access)
  end

  def test_no_page_opens_without_signing_in
    [ true, false ].each do |enabled|
      set_anonymous_git_access(enabled)
      [ '/', "/#{public_repo.path_with_namespace}", "/#{public_repo.path_with_namespace}/pulls",
        "/#{private_repo.path_with_namespace}", "/profile/#{stranger.username}" ].each { |path| assert_sign_in_required(path) }
    end

    get new_user_session_path
    assert_response :success, 'the sign-in page itself opens'
  end

  def test_a_public_repository_is_public_to_every_signed_in_user
    set_anonymous_git_access(false)
    assert public_repo.public_to?(stranger)

    sign_in stranger
    get "/#{public_repo.path_with_namespace}"
    assert_response :success, 'no team or repository membership needed'
    get "/#{private_repo.path_with_namespace}"
    assert_response :not_found
  end

  def test_the_setting_decides_git_pulls_without_credentials
    set_anonymous_git_access(true)
    assert public_repo.public_to?(nil)
    body = anonymous_raw(public_repo)
    assert_equal GitApi::BaseService::STATUS_SUCCESS, body['result']
    assert body['is_public'], 'content pulled without credentials may be cached publicly'
    assert_not_equal GitApi::BaseService::STATUS_SUCCESS, anonymous_raw(private_repo)['result']

    set_anonymous_git_access(false)
    refute public_repo.public_to?(nil)
    assert_not_equal GitApi::BaseService::STATUS_SUCCESS, anonymous_raw(public_repo)['result']
  end
end
