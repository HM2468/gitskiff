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

    test 'offers every section and edits the selected one' do
      sign_in @admin
      get '/admin/system_settings', params: { key: 'mail' }

      assert_response :success
      SystemSetting::Registry.keys.each { |key| assert_select "button[data-value='#{key}']" }
      assert_select 'section', count: 1
      assert_select "section#mail form[action='/admin/system_settings/mail']"
    end

    # The button posts the section's form to another action (formaction), where
    # a CSRF token bound to the form's own action would be refused
    test 'the test mail button passes the forgery protection' do
      sign_in @admin
      ActionController::Base.allow_forgery_protection = true
      get '/admin/system_settings', params: { key: 'mail' }
      form = css_select("section#mail form").first
      token = form.css("input[name='authenticity_token']").first['value']
      action = form.css('button[formaction]').first['formaction']

      post action, params: { authenticity_token: token, _method: 'patch' }

      assert_not_equal 422, response.status
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    test 'falls back to the first section for an unknown key' do
      sign_in @admin
      get '/admin/system_settings', params: { key: 'nope' }

      assert_select "section##{SystemSetting::Registry.keys.first}"
    end

    test 'is hidden from other users' do
      sign_in create_user('settings-member')
      get '/admin/system_settings'

      assert_response :not_found
    end

    test 'saves a section and restores its default' do
      sign_in @admin
      patch '/admin/system_settings/limits', params: { setting: { config: { bulk_push_refs_threshold: 9,
                                                                            repo_concurrency_quota: 7 }.to_json } }

      assert_redirected_to '/admin/system_settings?key=limits'
      setting = SystemSetting.find_by!(key: 'limits')
      assert_equal 9, setting.value['bulk_push_refs_threshold']
      assert_equal 7, Repo.new.concurrence_quota

      delete '/admin/system_settings/limits'
      assert_equal({}, setting.reload.value)
      SystemSetting.reset_cache
      assert_equal 5, Repo.new.concurrence_quota, 'falls back to the settings.yml default'
    end

    test 'renders field errors without saving' do
      sign_in @admin
      # The seeded database already holds the 'mail' section (db/seeds), so
      # "without saving" means: no row created, and an existing row is left
      # untouched.
      count = SystemSetting.count
      row = SystemSetting.find_by(key: 'mail')
      stamp = row&.updated_at

      patch '/admin/system_settings/mail', params: { setting: { enabled: '1', config: { port: 0 }.to_json } }

      assert_response :unprocessable_entity
      assert_equal count, SystemSetting.count, 'invalid input must not create a row'
      assert_equal stamp, row.reload.updated_at, 'invalid input must not save' if row
    end

    test 'the sign-up switch returns to its system settings section' do
      sign_in @admin
      patch '/admin/system_settings/signup', params: { setting: { enabled: '0' } }

      assert_redirected_to admin_system_settings_path(key: :signup)
      assert_equal false, SystemSetting.find_by!(key: 'signup').value['enabled']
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
