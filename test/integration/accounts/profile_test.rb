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
  # size check. The flash is the model's full error message
  # (activerecord.errors.models.user.attributes.avatar.too_large), as for the
  # :invalid content-type case above; both only assert presence here.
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

    get "/#{user.username}/workspaces"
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
  # Email roles and verification: app/models/email.rb; the mail addresses they
  # pick: User#security_email_address / #notification_email_address.

  def add_verified_email(user, label)
    user.emails.create!(email: "#{user.username}-#{label}@example.com", state: :active, confirmed_at: Time.current)
  end

  def add_pending_email(user, label)
    user.emails.create!(email: "#{user.username}-#{label}@example.com", state: :pending)
  end

  def test_assigning_a_role_moves_only_that_role
    user = signed_in_user('itest-email-assign')
    primary = user.reload.primary_email
    extra = add_verified_email(user, 'extra')

    put settings_path(user, "emails/#{extra.id}/notification")
    assert_redirected_to settings_path(user, 'emails')
    assert_response :see_other
    assert_equal [ :notification ], extra.reload.roles
    assert_equal %i[primary commit security], primary.reload.roles, 'the other roles stay where they were'
    assert_equal extra.email, user.reload.notification_email_address

    put settings_path(user, "emails/#{extra.id}/primary")
    assert_equal %i[primary notification], extra.reload.roles, 'primary no longer drags security along'
    assert_equal extra.email, user.reload.email, 'the account address follows the primary role'
    assert_equal primary.email, user.security_email_address
  end

  def test_role_cards_of_a_verified_email_are_buttons
    user = signed_in_user('itest-email-cards')
    extra = add_verified_email(user, 'cards')
    pending = add_pending_email(user, 'cards-pending')

    get settings_path(user, 'emails')
    assert_response :success
    %w[primary commit security notification].each do |role|
      assert_select "form[action='#{settings_path(user, "emails/#{extra.id}/#{role}")}'] button.selection-card"
      assert_select "form[action='#{settings_path(user, "emails/#{pending.id}/#{role}")}']", count: 0
    end
    assert_select "form[action='#{settings_path(user, "emails/#{extra.id}/primary")}'][data-turbo-confirm]"
  end

  def test_a_pending_email_cannot_take_a_role
    user = signed_in_user('itest-email-pending-role')
    pending = add_pending_email(user, 'pending')

    put settings_path(user, "emails/#{pending.id}/commit")
    assert_equal I18n.t('profiles.emails.errors.role_needs_verified'), flash[:alert]
    assert_empty pending.reload.roles
    assert user.reload.primary_email.commit?
  end

  def test_destroy_email_refuses_a_role_holding_email
    user = signed_in_user('itest-email-role')
    primary = user.reload.primary_email

    delete settings_path(user, "emails/#{primary.id}")
    assert_redirected_to settings_path(user, 'emails')
    assert_equal I18n.t('profiles.emails.errors.remove_role_email'), flash[:alert]
    assert Email.exists?(primary.id), 'the role-holding email is never destroyed'
  end

  def test_destroy_email_removes_a_role_free_email
    user = signed_in_user('itest-email-free')
    extra = add_verified_email(user, 'free')

    delete settings_path(user, "emails/#{extra.id}")
    assert_redirected_to settings_path(user, 'emails')
    assert_equal I18n.t('profiles.emails.flash.removed'), flash[:notice]
    refute Email.exists?(extra.id)
  end

  def test_confirm_without_a_token_matches_nothing
    user = signed_in_user('itest-email-blank-token')
    extra = add_verified_email(user, 'verified')
    confirmed_at = extra.confirmed_at

    get '/login/account-confirm'
    assert_equal I18n.t('profiles.emails.flash.invalid_confirmation'), flash[:alert]
    assert_equal confirmed_at.to_i, extra.reload.confirmed_at.to_i, 'a verified email is not confirmed again'
  end

  def test_confirm_verifies_a_pending_email
    user = signed_in_user('itest-email-confirm')
    pending = add_pending_email(user, 'confirm')

    get '/login/account-confirm', params: { confirmation_token: pending.confirmation_token }
    assert_equal I18n.t('profiles.emails.flash.verified', email: pending.email), flash[:notice]
    assert pending.reload.active?
    assert_nil pending.confirmation_token
  end

  def test_an_expired_link_does_not_verify
    user = signed_in_user('itest-email-expired')
    pending = add_pending_email(user, 'expired')
    pending.update_column(:confirmation_sent_at, (Devise.confirm_within + 1.hour).ago)

    get '/login/account-confirm', params: { confirmation_token: pending.confirmation_token }
    assert_equal I18n.t('profiles.emails.errors.link_expired'), flash[:alert]
    assert Email.unscoped.find(pending.id).pending?
  end

  # Adding an address reserves nothing: the account that verifies it first gets it
  def test_a_pending_email_does_not_block_its_owner
    squatter = IntegrationTests::Fixtures.create_user('itest-email-squatter')
    address  = "itest-email-owned-#{SecureRandom.hex(3)}@example.com"
    squatted = squatter.emails.create!(email: address, state: :pending)

    owner = signed_in_user('itest-email-owner')
    post settings_path(owner, 'emails'), params: { email: address }
    assert_equal I18n.t('profiles.emails.flash.created', email: address), flash[:notice]
    owned = owner.emails.whole.find_by!(email: address)

    get '/login/account-confirm', params: { confirmation_token: owned.confirmation_token }
    assert owned.reload.active?

    refute squatted.reload.confirm!, 'the address is taken once another account verified it'
    assert_includes squatted.errors.full_messages, I18n.t('profiles.emails.errors.taken')
    assert Email.unscoped.find(squatted.id).pending?
  end

  def test_resend_rotates_the_link_and_is_rate_limited
    user = signed_in_user('itest-email-resend')
    pending = add_pending_email(user, 'resend')
    old_token = pending.confirmation_token

    post settings_path(user, "emails/#{pending.id}/resend")
    assert_equal I18n.t('profiles.emails.errors.resend_too_soon', seconds: Email::RESEND_INTERVAL.to_i), flash[:alert]

    pending.update_column(:confirmation_sent_at, 2.minutes.ago)
    post settings_path(user, "emails/#{pending.id}/resend")
    assert_equal I18n.t('profiles.emails.flash.resent'), flash[:notice]
    refute_equal old_token, pending.reload.confirmation_token, 'the old link stops working'

    (Email::MAX_DAILY_SENDS - pending.daily_send_count).times do
      Rails.cache.increment("email:send_count:#{pending.email}:#{Date.current}", 1)
    end
    pending.update_column(:confirmation_sent_at, 2.minutes.ago)
    post settings_path(user, "emails/#{pending.id}/resend")
    assert_equal I18n.t('profiles.emails.errors.daily_limit', count: Email::MAX_DAILY_SENDS), flash[:alert]
  end

  def test_mail_goes_to_the_role_addresses
    user = IntegrationTests::Fixtures.create_user('itest-email-routes')
    security = add_verified_email(user, 'security').tap { |email| email.assign_role!(:security) }
    notification = add_verified_email(user, 'notification').tap { |email| email.assign_role!(:notification) }

    channel = ->(key) do
      delivery = Struct.new(:recipient, :payload).new(user.reload, {})
      Dispatcher::Channels::Email.new(delivery).send(:addresses, Struct.new(:event_key).new(key))
    end
    assert_equal [ security.email ], channel.('system.ssh_key_added')
    assert_equal [ notification.email ], channel.('system.team_created')
    assert_equal [ notification.email ], channel.('ticket.assigned')

    ActionMailer::Base.deliveries.clear
    user.send_reset_password_instructions
    assert_equal [ security.email ], ActionMailer::Base.deliveries.last.to, 'Devise security mail'
  end

  # restrict_push_own_commit accepts every verified address of the pusher
  def test_commit_emails_cover_every_verified_email
    user = IntegrationTests::Fixtures.create_user('itest-email-commit')
    extra = add_verified_email(user, 'commit')
    pending = add_pending_email(user, 'commit-pending')

    assert_includes user.commit_emails, extra.email
    assert_includes user.commit_emails, user.email
    refute_includes user.commit_emails, pending.email
  end
end
