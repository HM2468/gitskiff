# frozen_string_literal: true

require_relative '../../test_helper'

# Profile settings on the Web (/:username/settings/*): account info,
# username change, avatar, initial branch, password, personal access tokens
# and notification preferences.
# Every case signs in as a user of its own.
class AccountProfileIntegrationTest < IntegrationTests::TestCase
  def signed_in_user(prefix)
    IntegrationTests::Fixtures.create_user(prefix).tap { |user| sign_in user }
  end

  def settings_path(user, rest = nil) = "/#{user.username}/settings#{"/#{rest}" if rest}"

  # --- account information ------------------------------------------------

  def test_mcp_page_shows_server_url_and_agent_flow
    user = signed_in_user('itest-profile')
    get settings_path(user, 'mcp')
    assert_response :success

    assert_includes response.body, OauthResources.mcp
    assert_includes response.body, 'claude mcp add'
    assert_includes response.body, 'codex mcp login', 'per-client summary row'
    assert_includes response.body, "/#{user.username}/settings/mcp/clients", 'full-guide link'
    # Revocation link points at the applications settings tab
    assert_includes response.body, "/#{user.username}/settings/applications"
  end

  # The per-client guide page opened from the MCP settings summary card
  def test_mcp_clients_guide_shows_per_client_guides
    user = signed_in_user('itest-profile-mcp-guide')
    get settings_path(user, 'mcp/clients')
    assert_response :success

    assert_includes response.body, OauthResources.mcp
    assert_includes response.body, 'claude mcp add'
    assert_includes response.body, 'codex mcp login'
    # Manual registration section carries the account's MCP application
    assert_includes response.body, OauthApplication::MCP_REDIRECT_URI
    assert_includes response.body, user.oauth_applications.mcp.first.uid
    # Back link in the header returns to the MCP settings page
    assert_includes response.body, "href=\"#{settings_path(user, 'mcp')}\""
  end

  def test_account_page_and_profile_update
    user = signed_in_user('itest-profile')
    get settings_path(user)
    assert_response :success

    put settings_path(user, 'update'), params: { name: 'Itest Renamed', motto: 'itest motto' }
    assert_redirected_to settings_path(user)
    user.reload
    assert_equal [ 'Itest Renamed', 'itest motto' ], [ user.name, user.motto ]
    assert_equal 'Itest Renamed', user.namespace.name, 'the namespace follows the display name'
  end

  def test_username_change_moves_the_namespace
    user = signed_in_user('itest-rename')
    new_name = "itest-renamed-#{SecureRandom.hex(3)}"

    put settings_path(user, 'update_username'), params: { username: new_name }
    assert_redirected_to "/#{new_name}/settings"
    assert_equal new_name, user.reload.username
    assert_equal new_name, Namespace.find_by!(kind: 'user', entity_id: user.id).path
  end

  def test_username_change_rejects_a_taken_or_invalid_name
    user = signed_in_user('itest-rename-bad')
    original = user.username

    [ bob.username, demo_team.path, 'x' ].each do |candidate|
      put settings_path(user, 'update_username'), params: { username: candidate }
      assert_redirected_to "/#{original}/settings", 'back to the persisted username'
      assert flash[:alert].present?, "#{candidate} must be rejected"
      assert_equal original, user.reload.username
    end
  end

  # --- avatar -----------------------------------------------------------------

  # A 1x1 PNG
  PNG = [ '89504e470d0a1a0a0000000d4948445200000001000000010806000000' \
          '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082' ].pack('H*')

  def upload(bytes, filename, content_type)
    Tempfile.create([ 'itest-avatar', File.extname(filename) ]) do |file|
      file.binmode
      file.write(bytes)
      file.rewind
      yield Rack::Test::UploadedFile.new(file.path, content_type, true, original_filename: filename)
    end
  end

  def test_avatar_upload_stores_the_image_in_minio
    user = signed_in_user('itest-avatar')
    get settings_path(user)

    upload(PNG, 'me.png', 'image/png') do |file|
      post settings_path(user, 'upload_avatar'), params: { file: }
    end
    assert_redirected_to settings_path(user)
    assert_equal I18n.t('profiles.show.avatar_updated'), flash[:notice]
    avatar = user.reload.avatar
    assert_match %r{\A/images/[^/]+/avatars/user/#{user.id}_\d+\.png\z}, avatar

    get avatar
    assert_response :success
    assert_equal 'image/png', response.media_type
    assert_equal PNG, response.body.b
  end

  def test_avatar_upload_rejects_missing_or_non_image_files
    user = signed_in_user('itest-avatar-bad')

    post settings_path(user, 'upload_avatar')
    assert_equal I18n.t('profiles.show.avatar_no_file'), flash[:alert]

    upload('not an image', 'notes.txt', 'text/plain') do |file|
      post settings_path(user, 'upload_avatar'), params: { file: }
    end
    assert flash[:alert].present?
    assert_nil user.reload.avatar
  end

  # Avatarizable::MAX_SIZE (5 megabytes); content type is checked first, so an
  # oversized file still needs a recognized image content type to reach the
  # size check. Not asserting on the exact flash text here: errors.add(:avatar,
  # :too_large) has no activerecord/errors translation, so it currently
  # renders as "Translation missing" (see report) — same gap as the
  # :invalid content-type case above, which only asserts presence too.
  def test_avatar_upload_rejects_a_file_over_the_size_limit
    user = signed_in_user('itest-avatar-big')
    oversized = 'x' * (Avatarizable::MAX_SIZE + 1)

    upload(oversized, 'big.png', 'image/png') do |file|
      post settings_path(user, 'upload_avatar'), params: { file: }
    end
    assert flash[:alert].present?
    assert_nil user.reload.avatar
  end

  # --- initial branch ----------------------------------------------------------
  # The update endpoint (/namespaces/:id/update) is covered in
  # namespaces/web_test.rb; here: the page and its effect on new repos

  def test_general_page_shows_initial_branch_and_new_repos_use_it
    user = signed_in_user('itest-init-branch')
    user.namespace.update!(initial_branch: 'itest-trunk')

    # The initial branch section lives on the General settings page now
    get settings_path(user)
    assert_response :success
    assert_includes response.body, 'value="itest-trunk"'

    repo = IntegrationTests::Fixtures.create_repo(user, path: 'init-branch', user:)
    assert_equal 'itest-trunk', repo.reload.default_branch
    assert repo.repository.branch_exists?('itest-trunk')
  end

  # --- password -------------------------------------------------------------------

  NEW_PASSWORD = 'Itest-new-pass1'

  def change_password(user, current, password, confirmation = password)
    put settings_path(user, 'password'),
        params: { current_password: current, password:, password_confirmation: confirmation }
  end

  def test_password_change_signs_out_and_takes_the_new_password
    user = signed_in_user('itest-password')
    get settings_path(user, 'password')
    assert_response :success

    change_password(user, User::INITIAL_PASSWORD, NEW_PASSWORD)
    assert_redirected_to '/login'
    get settings_path(user)
    assert_redirected_to '/login', 'the change signs the user out'

    post '/login', params: { user: { email: user.email, password: User::INITIAL_PASSWORD } }
    get settings_path(user)
    assert_redirected_to '/login', 'the old password no longer works'

    post '/login', params: { user: { email: user.email, password: NEW_PASSWORD } }
    get settings_path(user)
    assert_response :success
  end

  def test_password_change_rejects_a_wrong_current_password_or_a_mismatch
    user = signed_in_user('itest-password-bad')
    digest = user.encrypted_password

    change_password(user, 'not-the-password', NEW_PASSWORD)
    assert_response :unprocessable_entity
    change_password(user, User::INITIAL_PASSWORD, NEW_PASSWORD, "#{NEW_PASSWORD}x")
    assert_response :unprocessable_entity
    assert_equal digest, user.reload.encrypted_password

    get settings_path(user)
    assert_response :success, 'a rejected change keeps the session'
  end

  # A freshly created user with need_change_password set (as an admin-created
  # or admin-reset account would be, see admin/users_test.rb) is forced to the
  # change-password page on every page until it changes its password.
  def test_forced_password_change_blocks_every_page_until_changed
    user = IntegrationTests::Fixtures.create_user('itest-forced-pw')
    user.update_column(:need_change_password, true)

    post '/login', params: { user: { email: user.email, password: User::INITIAL_PASSWORD } }
    assert_response :redirect
    assert_not_equal '/login', URI(response.location).path, 'the password is still accepted'

    get settings_path(user)
    assert_redirected_to settings_path(user, 'password')

    get "/#{user.username}/home"
    assert_redirected_to settings_path(user, 'password'), 'the redirect applies to any page, not just settings'

    # The change-password page itself stays reachable
    get settings_path(user, 'password')
    assert_response :success

    change_password(user, User::INITIAL_PASSWORD, NEW_PASSWORD)
    assert_redirected_to '/login'
    refute user.reload.need_change_password

    post '/login', params: { user: { email: user.email, password: NEW_PASSWORD } }
    get settings_path(user)
    assert_response :success, 'the flag is cleared, so the site opens normally now'
  end

  # --- personal access tokens -------------------------------------------------

  def test_create_shows_the_raw_token_once
    user = signed_in_user('itest-pat')
    get settings_path(user, 'access_tokens')
    assert_response :success

    post settings_path(user, 'access_tokens'),
         params: { personal_access_token: { name: 'itest web token', expiry: '30',
                                            scopes: { repo: 'read', ticket: 'write', bogus: 'write' } } }
    assert_response :success
    pat = user.personal_access_tokens.find_by!(name: 'itest web token')
    assert_equal %w[repo:read ticket:write], pat.scopes.sort
    assert_in_delta 30.days.from_now, pat.expires_at, 1.minute
    raw = response.body[/#{PersonalAccessToken::TOKEN_PREFIX}[\w-]+/o]
    assert raw, 'the create response shows the raw token'
    assert_equal pat.token_digest, PersonalAccessToken.digest(raw)

    get settings_path(user, 'access_tokens')
    assert_not_includes response.body, raw, 'the raw token is never shown again'
  end

  def test_invalid_token_is_not_created
    user = signed_in_user('itest-pat-bad')

    post settings_path(user, 'access_tokens'),
         params: { personal_access_token: { name: '', expiry: '30', scopes: { repo: 'read' } } }
    assert_response :unprocessable_entity
    assert_not PersonalAccessToken.exists?(user_id: user.id)
  end

  def test_revoke_only_own_tokens
    user = signed_in_user('itest-pat-revoke')
    own = user.personal_access_tokens.create!(name: 'itest own', scopes: %w[repo:read], expiry: '30')
    other = IntegrationTests::Fixtures.create_user('itest-pat-other')
                                      .personal_access_tokens.create!(name: 'itest other', scopes: %w[repo:read], expiry: '30')

    delete settings_path(user, "access_tokens/#{own.id}")
    assert_redirected_to settings_path(user, 'access_tokens')
    assert own.reload.revoked?

    delete settings_path(user, "access_tokens/#{other.id}")
    assert flash[:alert].present?
    assert_not other.reload.revoked?
  end

  # --- notification preferences --------------------------------------------------

  # The first cell a user may switch (not locked)
  def configurable_cell(user)
    EventBus::Preferences::UserSettings.new(user).matrix.flat_map(&:last)
      .flat_map { |_key, cells| cells.values.compact }.find { |cell| !cell.locked } || flunk('no configurable cell')
  end

  def test_notification_preference_update_and_reset
    user = signed_in_user('itest-notify-prefs')
    get settings_path(user, 'notifications')
    assert_response :success

    cell = configurable_cell(user)
    patch settings_path(user, 'notifications'),
          params: { event_key: cell.event_key, channel: cell.channel, enabled: cell.default ? '0' : '1' }
    assert_response :see_other
    assert_equal !cell.default, NotifyPreference.global.find_by!(user:, event_key: cell.event_key, channel: cell.channel).enabled

    patch settings_path(user, 'notifications'), params: { event_key: '*', channel: cell.channel, enabled: '0' }
    assert_equal 2, NotifyPreference.global.where(user:).count

    delete settings_path(user, 'notifications')
    assert_response :see_other
    assert_empty NotifyPreference.global.where(user:), 'reset restores every default'
  end

  def test_notification_preference_rejects_unknown_cells
    user = signed_in_user('itest-notify-bad')

    patch settings_path(user, 'notifications'), params: { event_key: 'no.such.event', channel: 'email', enabled: '0' }
    assert_response :unprocessable_content
    patch settings_path(user, 'notifications'), params: { event_key: '*', channel: 'pigeon', enabled: '0' }
    assert_response :unprocessable_content
    assert_empty NotifyPreference.global.where(user:)
  end

  # --- emails -----------------------------------------------------------------
  # Email role rules: app/models/email.rb (prevent_role_email_destroy,
  # replacing_primary / #confirm!).

  def test_destroy_email_refuses_a_role_holding_email
    user = signed_in_user('itest-email-role')
    primary = user.reload.primary_email
    assert primary.primary? && primary.commit?, 'the seeded primary email holds every role'

    delete settings_path(user, "emails/#{primary.id}")
    assert_redirected_to settings_path(user, 'emails')
    assert_includes flash[:alert], 'Before unbinding', 'a role-holding email cannot be unbound directly'
    assert Email.exists?(primary.id), 'the role-holding email is never destroyed'
  end

  def test_destroy_email_removes_a_role_free_email
    user = signed_in_user('itest-email-free')
    extra = user.emails.create!(email: "itest-email-free-extra-#{SecureRandom.hex(3)}@example.com",
                                 state: :active, confirmed_at: Time.now)

    delete settings_path(user, "emails/#{extra.id}")
    assert_redirected_to settings_path(user, 'emails')
    assert_equal I18n.t('profiles.emails.flash.removed'), flash[:notice]
    refute Email.exists?(extra.id)
  end

  # Email#confirm! (state: replacing_primary -> active): no web form can put
  # an email in this state today (profiles#create_email always builds
  # :pending), so the fixture builds the row directly and exercises the real
  # confirm flow through the account-confirm endpoint.
  def test_replacing_primary_email_confirm_replaces_the_old_primary
    user = signed_in_user('itest-email-replace')
    old_primary = user.reload.primary_email
    assert old_primary.commit?, 'the seeded primary email also carries the commit role'

    new_email = user.emails.create!(email: "itest-email-replace-new-#{SecureRandom.hex(3)}@example.com",
                                     state: :replacing_primary)

    get '/login/account-confirm', params: { confirmation_token: new_email.confirmation_token }
    assert_redirected_to settings_path(user, 'emails')
    assert_equal I18n.t('profiles.emails.flash.verified'), flash[:notice]

    new_email.reload
    assert new_email.active?
    assert new_email.primary?
    assert new_email.commit?, 'the commit role is inherited from the old primary'
    refute Email.exists?(old_primary.id), 'the old primary email is destroyed once replaced'
    assert_equal new_email.email, user.reload.email
  end
end
