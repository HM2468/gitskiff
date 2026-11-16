# frozen_string_literal: true

require_relative '../../test_helper'

# Devise account flows on the Web: sign up, email confirmation (and its
# resend), log in / log out and password reset. Every case acts on a user of its own. The
# sign-up and mail switches are stubbed on, so the cases do not depend on
# what the settings stage left in system_settings (and never write it).
class AccountAuthIntegrationTest < IntegrationTests::TestCase
  include IntegrationTests::MailInbox

  NEW_PASSWORD = 'Itest-new-pass1'

  setup do
    original = SystemSetting.method(:enabled?)
    stub_singleton_method(SystemSetting, :enabled?) do |key|
      %w[signup mail].include?(key.to_s) || original.call(key)
    end
  end

  teardown { restore_singleton_method(SystemSetting, :enabled?) }

  def log_in(login, password)
    post '/login', params: { user: { email: login, password: } }
  end

  # The profile page needs a session: it renders when signed in, otherwise
  # redirects to the login page
  def assert_signed_in(user)
    get "/#{user.username}/settings"
    assert_response :success
  end

  def assert_signed_out(user)
    get "/#{user.username}/settings"
    assert_redirected_to '/login'
  end

  # Token of the link a Devise mail carries, e.g. confirmation_token=...
  def token_from(mail, param)
    body = mail.html_part&.body&.decoded || mail.body.decoded
    body[/#{param}=([^"&\s]+)/, 1] || flunk("no #{param} in mail #{mail.subject.inspect}")
  end

  def test_sign_up_requires_email_confirmation_before_log_in
    username = "itest-signup-#{SecureRandom.hex(3)}"
    email = "#{username}@example.com"

    get '/signup'
    assert_response :success

    post '/', params: { user: { name: username, username:, email:,
                                password: NEW_PASSWORD, password_confirmation: NEW_PASSWORD } }
    assert_response :redirect
    user = User.find_by!(username:)
    assert_nil user.confirmed_at
    assert Namespace.exists?(kind: 'user', entity_id: user.id, path: username), 'sign-up creates the user namespace'

    log_in(email, NEW_PASSWORD)
    assert_signed_out(user)

    mail = assert_mail_delivered(to: email)
    get "/verification?confirmation_token=#{token_from(mail, 'confirmation_token')}"
    assert_response :redirect
    assert user.reload.confirmed_at.present?

    log_in(email, NEW_PASSWORD)
    assert_response :redirect
    assert_signed_in(user)
  end

  def test_sign_up_rejects_a_taken_username
    taken = IntegrationTests::Fixtures.create_user('itest-signup-taken')

    email = "fresh-#{SecureRandom.hex(3)}@example.com"
    post '/', params: { user: { name: 'x', username: taken.username, email:,
                                password: NEW_PASSWORD, password_confirmation: NEW_PASSWORD } }
    refute User.exists?(email:), 'no account is created for a taken username'
    # The sign-up form opts out of Turbo, so Devise renders it again with 200
    assert_response :success
  end

  def test_sign_up_is_not_found_when_disabled
    restore_singleton_method(SystemSetting, :enabled?)
    stub_singleton_method(SystemSetting, :enabled?) { |key| key.to_s != 'signup' }

    get '/signup'
    assert_response :not_found
  end

  def test_log_in_by_email_or_username_and_log_out
    user = IntegrationTests::Fixtures.create_user('itest-login')

    log_in(user.email, User::INITIAL_PASSWORD)
    assert_response :redirect
    assert_signed_in(user)

    delete '/logout'
    assert_response :redirect
    assert_signed_out(user)

    log_in(user.username, User::INITIAL_PASSWORD)
    assert_signed_in(user)
  end

  def test_wrong_password_is_rejected_and_counted
    user = IntegrationTests::Fixtures.create_user('itest-login-bad')

    log_in(user.email, 'not-the-password')
    assert_signed_out(user)
    assert_equal 1, user.reload.failed_attempts
  end

  def test_password_reset_by_mail
    user = IntegrationTests::Fixtures.create_user('itest-reset')

    get '/password/new'
    assert_response :success
    post '/password', params: { user: { email: user.email } }
    assert_response :redirect

    token = token_from(assert_mail_delivered(to: user.email), 'reset_password_token')
    get "/password/edit?reset_password_token=#{token}"
    assert_response :success

    put '/password', params: { user: { reset_password_token: token, password: NEW_PASSWORD,
                                       password_confirmation: NEW_PASSWORD } }
    assert_redirected_to '/login'

    log_in(user.email, User::INITIAL_PASSWORD)
    assert_signed_out(user)
    log_in(user.email, NEW_PASSWORD)
    assert_signed_in(user)
  end

  def test_password_reset_rejects_an_invalid_token
    user = IntegrationTests::Fixtures.create_user('itest-reset-bad')
    digest = user.encrypted_password

    put '/password', params: { user: { reset_password_token: 'bogus', password: NEW_PASSWORD,
                                       password_confirmation: NEW_PASSWORD } }
    assert_response :success, 'the form is rendered again'
    assert_equal digest, user.reload.encrypted_password
  end

  # --- resend confirmation instructions -----------------------------------------

  def test_resend_confirmation_instructions_confirms_the_account
    user = IntegrationTests::Fixtures.create_user('itest-resend-confirm')
    user.update_columns(confirmed_at: nil)

    get '/verification/new'
    assert_response :success

    post '/verification', params: { user: { email: user.email } }
    assert_redirected_to '/login'
    mail = assert_mail_delivered(to: user.email)

    get "/verification?confirmation_token=#{token_from(mail, 'confirmation_token')}"
    assert_response :redirect
    assert user.reload.confirmed_at.present?
  end

  # Not paranoid: unknown and already-confirmed addresses get the form back
  # with an error, and no mail goes out
  def test_resend_confirmation_rejects_unknown_or_confirmed_emails
    confirmed = IntegrationTests::Fixtures.create_user('itest-resend-done')

    [ "nobody-#{SecureRandom.hex(3)}@example.com", confirmed.email ].each do |email|
      assert_no_difference -> { ActionMailer::Base.deliveries.size } do
        post '/verification', params: { user: { email: } }
      end
      assert_response :success, "#{email}: the form is rendered again"
    end
  end

  def test_resend_confirmation_is_not_found_without_mail
    restore_singleton_method(SystemSetting, :enabled?)
    stub_singleton_method(SystemSetting, :enabled?) { |key| key.to_s != 'mail' }

    get '/verification/new'
    assert_response :not_found
    post '/verification', params: { user: { email: 'anyone@example.com' } }
    assert_response :not_found
  end
end
