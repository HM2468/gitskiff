# frozen_string_literal: true

require 'test_helper'

module Admin
  class SystemSettingsTest < ActionDispatch::IntegrationTest
    include Devise::Test::IntegrationHelpers

    self.use_transactional_tests = true

    setup do
      SystemSetting.reset_cache
      @admin = create_user('settings-admin', super_admin: true)
    end

    teardown { SystemSetting.reset_cache }

    test 'lists every registry section' do
      sign_in @admin
      get '/admin/system_settings'

      assert_response :success
      SystemSetting::Registry.keys.each { |key| assert_select "section##{key} form[action='/admin/system_settings/#{key}']" }
    end

    test 'is hidden from other users' do
      sign_in create_user('settings-member')
      get '/admin/system_settings'

      assert_response :not_found
    end

    test 'saves a section and restores its default' do
      sign_in @admin
      patch '/admin/system_settings/limits', params: { setting: { push_rules_max_commits: '42', repo_import_daily_limit: '9' } }

      assert_redirected_to '/admin/system_settings#limits'
      setting = SystemSetting.find_by!(key: 'limits')
      assert_equal 42, setting.value['push_rules_max_commits']
      assert_equal @admin, setting.updated_by

      delete '/admin/system_settings/limits'
      assert_nil SystemSetting.find_by(key: 'limits')
    end

    test 'renders field errors without saving' do
      sign_in @admin
      patch '/admin/system_settings/mail', params: { setting: { enabled: '1', port: '0' } }

      assert_response :unprocessable_entity
      assert_nil SystemSetting.find_by(key: 'mail')
    end

    test 'the user list sign-up switch returns to the user list' do
      sign_in @admin
      patch '/admin/system_settings/signup', params: { return_to: 'users', setting: { enabled: '0' } }

      assert_redirected_to '/admin/users'
      assert_equal false, SystemSetting.find_by!(key: 'signup').enabled
    end

    test 'unknown sections are not found' do
      sign_in @admin
      patch '/admin/system_settings/nope', params: { setting: { enabled: '1' } }

      assert_response :not_found
    end

    private

    def create_user(username, super_admin: false)
      user = User.new(username:, name: username, email: "#{username}@example.com", password: 'Passw0rd!')
      user.skip_confirmation!
      user.assign_admin_roles(super_admin:, can_create_team: false)
      user.save!
      user
    end
  end
end
