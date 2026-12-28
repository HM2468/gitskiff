# frozen_string_literal: true

require_relative '../../test_helper'
require 'open3'
require 'tmpdir'

class AccountKeysIntegrationTest < IntegrationTests::TestCase
  include IntegrationTests::MailInbox

  def account = @account ||= IntegrationTests::Fixtures.create_user('itest-keys')
  def settings_path = "/#{account.username}/settings"

  def test_ssh_key_can_be_added_renamed_and_removed
    sign_in account
    Dir.mktmpdir('gitskiff-itest-ssh-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'itest', '-f', private_key)
      assert status.success?, "ssh-keygen failed: #{err}"
      public_key = File.read("#{private_key}.pub").strip

      post "#{settings_path}/keys", params: { kind: 'ssh', key: { title: 'itest ssh key', key: public_key } }
      assert_response :redirect
      key = account.keys.find_by!(title: 'itest ssh key')
      assert_equal public_key, key.key

      put "#{settings_path}/keys/#{key.id}", params: { kind: 'ssh', key: { title: 'itest renamed key' } }
      assert_response :redirect
      assert_equal 'itest renamed key', key.reload.title

      delete "#{settings_path}/keys/#{key.id}", params: { kind: 'ssh' }
      assert_response :redirect
      assert_not Key.exists?(key.id)
    end
  end

  def test_ssh_key_validation_errors_are_surfaced_on_the_form
    sign_in account
    Dir.mktmpdir('gitskiff-itest-ssh-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'itest', '-f', private_key)
      assert status.success?, "ssh-keygen failed: #{err}"
      public_key = File.read("#{private_key}.pub").strip

      # A truncated line passes the loose format regex but its blob no longer
      # matches the declared field lengths — the error must show under the
      # key field, not silently keep the form open.
      type, content, = public_key.split
      mangled = [ type, content[0..-5] ].join(' ')
      post "#{settings_path}/keys", params: { kind: 'ssh', key: { title: 'broken', key: mangled } }
      assert_response :unprocessable_entity
      assert_includes response.body, I18n.t('activerecord.errors.messages.generate_fail')

      # Re-adding one's own key is rejected with a visible message.
      post "#{settings_path}/keys", params: { kind: 'ssh', key: { title: 'good', key: public_key } }
      assert_response :redirect
      post "#{settings_path}/keys", params: { kind: 'ssh', key: { title: 'again', key: public_key } }
      assert_response :unprocessable_entity
      assert_includes response.body, I18n.t('activerecord.errors.messages.use_by_self')
    end
  end

  def test_gpg_key_import_extracts_fingerprint_and_verifies_account_email
    sign_in account
    # GnuPG derives its agent socket path from GNUPGHOME; macOS's default
    # temp path can exceed the Unix socket length limit, preventing the agent
    # from starting.
    Dir.mktmpdir('gpg-', ENV.fetch('TMPDIR', Dir.tmpdir)) do |dir|
      uid = "#{account.name} <#{account.email}>"
      env = { 'GNUPGHOME' => dir }
      _out, err, status = Open3.capture3(env, 'gpg', '--batch', '--no-tty', '--pinentry-mode', 'loopback',
                                        '--passphrase', '', '--quick-generate-key', uid, 'ed25519', 'sign', '0')
      assert status.success?, "gpg key generation failed: #{err}"
      public_key, err, status = Open3.capture3(env, 'gpg', '--batch', '--armor', '--export', account.email)
      assert status.success?, "gpg public-key export failed: #{err}"

      signed_text = 'itest detached GPG signature payload'
      payload_path = File.join(dir, 'payload.txt')
      signature_path = File.join(dir, 'payload.txt.asc')
      File.write(payload_path, signed_text)
      _out, err, status = Open3.capture3(env, 'gpg', '--batch', '--yes', '--pinentry-mode', 'loopback',
                                        '--passphrase', '', '--armor', '--detach-sign', '--local-user', account.email,
                                        '--output', signature_path, payload_path)
      assert status.success?, "gpg signing failed: #{err}"

      signature = Gitskiff::Gpg::Signature.allocate
      signature.instance_variable_set(:@signature_data, [ File.read(signature_path), signed_text ])
      verified = nil
      Gitskiff::Gpg.using_tmp_keychain do
        Gitskiff::Gpg::CurrentKeyChain.add(public_key)
        verified = signature.send(:verified_signature)
      end
      assert verified&.valid?, 'GPGME did not verify the generated detached signature'

      post "#{settings_path}/keys", params: { kind: 'gpg', gpg_key: { key: public_key } }
      assert_response :redirect
      key = account.gpg_keys.find_by!(key: public_key.strip)
      assert_match(/\A[0-9A-F]+\z/, key.fingerprint)
      assert key.verified?
      assert key.verified_and_belongs_to_email?(account.email)

      delete "#{settings_path}/keys/#{key.id}", params: { kind: 'gpg' }
      assert_response :redirect
      assert_not GpgKey.exists?(key.id)
    end
  end

  def test_email_can_be_added_and_removed
    sign_in account
    address = "itest-secondary-#{SecureRandom.hex(3)}@example.com"

    post "#{settings_path}/emails", params: { email: address }
    assert_response :redirect
    email = account.emails.unscoped.find_by!(email: address)
    assert email.pending?

    delete "#{settings_path}/emails/#{email.id}"
    assert_response :see_other
    assert_not Email.unscoped.exists?(email.id)
  end

  # --- email roles and confirmation -----------------------------------------------

  def test_email_roles_move_to_a_confirmed_email
    user = IntegrationTests::Fixtures.create_user('itest-email-roles')
    sign_in user
    primary = user.primary_email
    address = "itest-roles-#{SecureRandom.hex(3)}@example.com"
    post "/#{user.username}/settings/emails", params: { email: address }
    email = user.emails.unscoped.find_by!(email: address)

    put "/#{user.username}/settings/emails/#{email.id}/commit"
    assert_redirected_to "/#{user.username}/settings/emails"
    assert flash[:alert].present?, 'a pending email takes no role'
    assert_not email.reload.commit?

    get "/login/account-confirm?confirmation_token=#{email.confirmation_token}"
    assert_equal I18n.t('profiles.emails.flash.verified', email: address), flash[:notice]
    assert email.reload.active?

    put "/#{user.username}/settings/emails/#{email.id}/commit"
    assert_equal I18n.t('profiles.emails.flash.role_updated',
                        role: I18n.t('profiles.emails.roles.commit.label'), email: address), flash[:notice]
    assert email.reload.commit?
    assert_not primary.reload.commit?, 'a role has one owner'

    put "/#{user.username}/settings/emails/#{email.id}/primary"
    assert email.reload.primary?
    assert_not email.security? || email.notification?, 'primary moves on its own'
    assert_not primary.reload.primary?
    assert primary.security? && primary.notification?, 'the other roles stay where they were'
    assert_equal address, user.reload.email

    put "/#{user.username}/settings/emails/#{email.id}/bogus"
    assert_response :not_found
  end

  def test_resend_confirmation_for_a_pending_email
    original = SystemSetting.method(:enabled?)
    stub_singleton_method(SystemSetting, :enabled?) { |key| key.to_s == 'mail' || original.call(key) }
    user = IntegrationTests::Fixtures.create_user('itest-email-resend')
    sign_in user
    address = "itest-resend-#{SecureRandom.hex(3)}@example.com"
    post "/#{user.username}/settings/emails", params: { email: address }
    email = user.emails.unscoped.find_by!(email: address)
    confirm_link = "/login/account-confirm?confirmation_token=#{email.confirmation_token}"

    # The confirmation mail goes to the new address only, with the link
    mail = assert_mail_delivered(to: address, subject_includes: address)
    assert_equal [ address ], mail.to
    assert_includes mail.text_part.decoded, confirm_link
    assert_includes mail.html_part.decoded, confirm_link
    email.update_columns(confirmation_sent_at: 1.hour.ago)

    post "/#{user.username}/settings/emails/#{email.id}/resend"
    assert_redirected_to "/#{user.username}/settings/emails"
    assert_equal I18n.t('profiles.emails.flash.resent'), flash[:notice]
    assert_in_delta Time.current, email.reload.confirmation_sent_at, 1.minute
    assert_equal 2, mails_to(address).size, 'resend mails a new link'
    stale_link = confirm_link
    confirm_link = "/login/account-confirm?confirmation_token=#{email.confirmation_token}"
    refute_equal stale_link, confirm_link, 'the old link stops working'
    assert_includes last_mail_to(address).text_part.decoded, confirm_link

    # Confirming tells both the new and the primary address, without a link
    get confirm_link
    assert_equal I18n.t('profiles.emails.flash.verified', email: address), flash[:notice]
    bound = assert_mail_delivered(to: user.email, subject_includes: address)
    assert_equal [ address, user.email ].sort, bound.to.sort
    refute_includes bound.text_part.decoded, 'account-confirm'

    post "/#{user.username}/settings/emails/#{user.primary_email.id}/resend"
    assert flash[:alert].present?, 'an active email is already linked'
  ensure
    restore_singleton_method(SystemSetting, :enabled?)
  end

  def test_user_destroy_job_anonymizes_a_fixture_user
    user = IntegrationTests::Fixtures.create_user('itest-destroy-user')
    old_username = user.username

    Users::DestroyJob.perform_now(user.id)

    user.reload
    assert user.username.start_with?(old_username)
    assert user.username.end_with?('.del')
    assert_equal 'User logged out', user.name
  end
end
