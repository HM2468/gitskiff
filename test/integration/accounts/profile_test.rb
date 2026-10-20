# frozen_string_literal: true

require_relative '../../test_helper'

# Profile settings on the Web (/:username/settings/*): account info,
# username change, personal access tokens and notification preferences.
# Every case signs in as a user of its own.
class AccountProfileIntegrationTest < IntegrationTests::TestCase
  def signed_in_user(prefix)
    IntegrationTests::Fixtures.create_user(prefix).tap { |user| sign_in user }
  end

  def settings_path(user, rest = nil) = "/#{user.username}/settings#{"/#{rest}" if rest}"

  # --- account information ------------------------------------------------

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
end
