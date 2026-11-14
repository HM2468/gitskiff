# frozen_string_literal: true

require 'test_helper'

module Admin
  # Each admin panel needs its own bit in users.role (User::ADMIN_PANELS)
  class PanelsTest < ActionDispatch::IntegrationTest
    include Devise::Test::IntegrationHelpers

    self.use_transactional_tests = true

    setup do
      @super_admin = create_user('panels-super', super_admin: true)
      @users_admin = create_user('panels-users', panels: %i[users])
      @member      = create_user('panels-member')
    end

    test 'the dashboard lists only the granted panels, each in a new tab' do
      sign_in @users_admin
      get '/admin'

      assert_response :success
      assert_select "a[href='/admin/users'][target='_blank']"
      assert_select "a[href='/admin/system_settings']", count: 0
      assert_select "a[href='/admin/sidekiq']", count: 0
    end

    test 'Sidekiq follows the user language rather than browser or previous console selection' do
      sign_in @super_admin
      preference = Users::LocaleService.new(@super_admin.id)
      begin
        %w[zh-CN en zh-CN].each do |locale|
          preference.set(locale)
          get '/admin/sidekiq', headers: { 'Accept-Language' => locale == 'en' ? 'zh-CN' : 'en' }
          follow_redirect! if response.redirect?
          assert_response :success
          assert_equal locale, response.headers['Content-Language']
          assert_select "html[lang='#{locale}']"
        end
      ensure
        Rails.cache.delete("user-lang:#{@super_admin.id}")
      end
    end

    test 'a panel without its bit is not found' do
      sign_in @users_admin
      get '/admin/system_settings'

      assert_response :not_found
    end

    test 'users without any panel bit cannot open the dashboard' do
      sign_in @member
      get '/admin'

      # require_admin_panel renders the 404 page (it no longer raises
      # RoutingError), same as a panel without its bit.
      assert_response :not_found
    end

    test 'a users admin cannot assign roles' do
      sign_in @users_admin
      patch "/admin/users/#{@member.id}", params: { user: { username: @member.username, super_admin: '1',
                                                            panels: { system_settings: '1' } } }

      assert_redirected_to '/admin/users'
      @member.reload
      assert_not @member.super_admin?
      assert_not @member.admin_role?
    end

    test 'a users admin cannot edit a super admin' do
      sign_in @users_admin
      get "/admin/users/#{@super_admin.id}/edit"

      assert_redirected_to '/admin/users'
    end

    test 'a super admin grants panel bits' do
      sign_in @super_admin
      patch "/admin/users/#{@member.id}", params: { user: { username: @member.username,
                                                            panels: { system_settings: '1', sidekiq: '0' } } }

      assert_equal %i[system_settings], @member.reload.admin_panels
    end

    private

    def create_user(username, super_admin: false, panels: [])
      user = User.new(username:, name: username, email: "#{username}@example.com", password: 'Passw0rd!')
      user.skip_confirmation!
      user.assign_admin_roles(super_admin:, can_create_team: false, panels:)
      user.save!
      user
    end
  end
end
