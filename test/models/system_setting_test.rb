# frozen_string_literal: true

require 'test_helper'

class SystemSettingTest < ActiveSupport::TestCase
  # Commit callbacks (cache clearing) must really run
  self.use_transactional_tests = false

  setup    { reset }
  teardown { reset }

  test 'falls back to settings.yml without a row' do
    assert_equal Settings.gitskiff.signup_enabled == true, SystemSetting.enabled?(:signup)
    assert_equal Settings.gitskiff.site_name, SystemSetting.get(:general, :site_name)
    assert_equal Settings.mailer.smtp.port.to_i, SystemSetting.get(:mail, :port)
    assert_not SystemSetting.customized?(:mail)
    assert_nil SystemSetting.smtp_settings
  end

  test 'a saved change applies at once' do
    SystemSetting.enabled?(:signup) # warm the cache
    save_section(:signup, enabled: !SystemSetting.enabled?(:signup))
    SystemSetting::Current.reset

    assert SystemSetting.customized?(:signup)
    assert_equal !(Settings.gitskiff.signup_enabled == true), SystemSetting.enabled?(:signup)
  end

  test 'blank plain fields use the default, blank secrets keep the stored one' do
    save_section(:mail, address: 'smtp.example.com', port: '2525', password: 's3cret', authentication: 'plain')
    setting = save_section(:mail, address: '', port: '2525', password: '', authentication: 'plain')

    assert_equal Settings.mailer.smtp.address, setting.field_value(setting.section.fields[:address])
    assert_equal 2525, SystemSetting.get(:mail, :port)
    assert_equal 's3cret', SystemSetting.get(:mail, :password)
    assert_equal 'smtp.example.com', save_section(:mail, address: 'smtp.example.com').reload.value['address']
  end

  test 'secrets are encrypted at rest and never cached' do
    save_section(:mail, password: 's3cret', authentication: 'plain')

    raw = SystemSetting.connection.select_value("SELECT secrets FROM system_settings WHERE key = 'mail'")
    assert_not_includes raw, 's3cret'
    assert SystemSetting.customized?(:mail) # fills the cache
    assert_not_includes Rails.cache.read(SystemSetting::CACHE_KEY).to_s, 's3cret'
    assert_equal 's3cret', SystemSetting.smtp_settings[:password]
  end

  test 'smtp settings drop credentials without authentication' do
    save_section(:mail, user_name: 'bot', password: 's3cret', authentication: 'none')

    assert_not SystemSetting.smtp_settings.key?(:user_name)
    assert_not SystemSetting.smtp_settings.key?(:password)
  end

  test 'validates fields against the registry' do
    setting = SystemSetting.new(key: 'mail')
    setting.assign_form(ActionController::Parameters.new(port: '70000', authentication: 'oauth'), nil)

    assert_not setting.valid?
    assert setting.errors.added?(:port, :less_than_or_equal_to, count: 65_535)
    assert setting.errors.added?(:authentication, :inclusion)
    assert_not SystemSetting.new(key: 'unknown').valid?
  end

  private

  def save_section(key, **params)
    setting = SystemSetting.find_or_initialize_by(key: key.to_s)
    setting.assign_form(ActionController::Parameters.new(params), nil)
    setting.save!
    setting
  end

  def reset
    SystemSetting.delete_all
    SystemSetting.reset_cache
  end
end
