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

  test 'a seeded row with an empty value reads the defaults' do
    load Rails.root.join('db/seeds/004_system_settings.rb')

    assert_equal SystemSetting::Registry.keys.sort, SystemSetting.pluck(:key).sort
    assert_equal Settings.mailer.smtp.address, SystemSetting.get(:mail, :address)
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

  test 'bulk push threshold defaults to ten and a saved change applies at once' do
    assert_equal 10, SystemSetting.get(:limits, :bulk_push_refs_threshold)
    save_section(:limits, config: { bulk_push_refs_threshold: 25 })
    SystemSetting::Current.reset
    assert_equal 25, SystemSetting.get(:limits, :bulk_push_refs_threshold)
    assert_equal 25, JSON.parse(SystemSetting.find_by!(key: 'limits').config_json)['bulk_push_refs_threshold']
  end

  test 'diff limits default to 200 KB / 500 files / 50000 lines / 5 a page and a saved change applies at once' do
    assert_equal 200.kilobytes, GitObject::Diff.patch_hard_limit_bytes
    assert_equal({ max_files: 500, max_lines: 50_000 }, Commit.max_diff_options)
    assert_equal 5, SystemSetting.get(:git_diff_limit, :files_per_page)

    save_section(:git_diff_limit,
                 config: { max_patch_bytes: 300_000, max_files: 50, max_lines: 1000, files_per_page: 20 })
    SystemSetting::Current.reset

    assert_equal 300_000, GitObject::Diff.patch_hard_limit_bytes
    assert_equal 30_000, GitObject::Diff.patch_safe_limit_bytes
    assert_equal({ max_files: 50, max_lines: 1000 }, Commit.max_diff_options)
    assert_equal 300_000, GitObject::DiffCollection.limits.max_patch_bytes
    assert_equal 20, SystemSetting.get(:git_diff_limit, :files_per_page)
  end

  test 'diff limits cannot exceed the Gitaly caps' do
    { max_patch_bytes: 512_000, max_files: 5000, max_lines: 250_000, files_per_page: 100 }.each do |field, cap|
      assert build_section(:git_diff_limit, config: { field => cap }).valid?, field.to_s
      assert_not build_section(:git_diff_limit, config: { field => cap + 1 }).valid?, field.to_s
    end
  end

  test 'the switch is a config key' do
    setting = save_section(:mail, config: { enabled: false, address: 'smtp.example.com', port: 2525 })

    assert_equal false, setting.value['enabled']
    assert_equal 'smtp.example.com', setting.value['address']
    assert_equal 2525, SystemSetting.get(:mail, :port)
    assert_not SystemSetting.enabled?(:mail)
  end

  test 'left out or blank keys use the default' do
    save_section(:mail, config: { address: 'smtp.example.com' })
    save_section(:mail, config: { address: '' })

    assert_equal Settings.mailer.smtp.address, SystemSetting.get(:mail, :address)
    assert_not SystemSetting.find_by!(key: 'mail').value.key?('address')
  end

  test 'saving the effective values back stores only the changed ones' do
    setting = SystemSetting.find_or_initialize_by(key: 'mail')
    config = JSON.parse(setting.config_json).merge('port' => 2525)
    saved = save_section(:mail, config:)

    assert_equal({ 'port' => 2525 }, saved.value)
  end

  test 'secrets are encrypted at rest and in the cache' do
    save_section(:mail, config: { password_secret: 's3cret', authentication: 'plain' })

    raw = SystemSetting.connection.select_value("SELECT value::text FROM system_settings WHERE key = 'mail'")
    assert_not_includes raw, 's3cret'
    assert SystemSetting.customized?(:mail) # fills the cache
    assert_not_includes Rails.cache.read(SystemSetting::CACHE_KEY).to_s, 's3cret'
    assert_equal 's3cret', SystemSetting.get(:mail, :password_secret)
    assert_equal 's3cret', SystemSetting.smtp_settings[:password]
  end

  test 'an unchanged secret keeps its ciphertext, a changed one is re-encrypted' do
    setting = save_section(:mail, config: { password_secret: 's3cret' })
    cipher = setting.value['password_secret']

    # config_json echoes the submitted text on the same instance; masking is
    # what a fresh (re)load generates from the stored values.
    assert_includes SystemSetting.find(setting.id).config_json, SystemSetting::SECRET_MASK
    assert_equal cipher, save_section(:mail, config: { password_secret: SystemSetting::SECRET_MASK }).value['password_secret']
    assert_equal cipher, save_section(:mail, config: { password_secret: 's3cret' }).value['password_secret']

    changed = save_section(:mail, config: { password_secret: 'n3w' })
    assert_not_equal cipher, changed.value['password_secret']
    assert_equal 'n3w', SystemSetting.get(:mail, :password_secret)

    assert_not save_section(:mail, config: { password_secret: '' }).value.key?('password_secret')
  end

  test 'smtp settings drop credentials without authentication' do
    save_section(:mail, config: { user_name: 'bot', password_secret: 's3cret', authentication: 'none' })

    assert_not SystemSetting.smtp_settings.key?(:user_name)
    assert_not SystemSetting.smtp_settings.key?(:password)
  end

  test 'validates config against the registry' do
    setting = build_section(:mail, config: { port: 70_000, authentication: 'oauth', tls: 'yes', enabled: true, foo: 1 })

    assert_not setting.valid?
    messages = setting.errors.where(:value).map(&:message)
    assert_equal 4, messages.size, messages.inspect
    assert(messages.any? { |m| m.start_with?('port') })
    assert(messages.any? { |m| m.include?('foo') })
    assert build_section(:general, config: { enabled: true }).invalid? # only toggle sections have a switch
    assert_not SystemSetting.new(key: 'unknown').valid?
  end

  test 'rejects malformed JSON and keeps the submitted text' do
    setting = build_section(:mail, config: '{"port": ')

    assert_not setting.valid?
    assert_equal '{"port": ', setting.config_json
    assert_not build_section(:mail, config: '[1]').valid?
  end

  private

  def build_section(key, **params)
    params[:config] = params[:config].to_json if params[:config].is_a?(Hash)
    setting = SystemSetting.find_or_initialize_by(key: key.to_s)
    setting.assign_form(ActionController::Parameters.new(params))
    setting
  end

  def save_section(key, **params)
    setting = build_section(key, **params)
    setting.save!
    setting
  end

  def reset
    SystemSetting.delete_all
    SystemSetting.reset_cache
  end
end
