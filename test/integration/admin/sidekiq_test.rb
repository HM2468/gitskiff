# frozen_string_literal: true

require 'test_helper'

module Admin
  # /admin/sidekiq is mounted behind a routing constraint (config/routes/admin.rb):
  # only a signed-in user holding the sidekiq panel bit reaches Sidekiq::Web,
  # everyone else falls through to the 404 page.
  class SidekiqTest < ActionDispatch::IntegrationTest
    include Devise::Test::IntegrationHelpers

    self.use_transactional_tests = true

    def create_user(prefix, super_admin: false, panels: [])
      username = "#{prefix}-#{SecureRandom.hex(3)}"
      user = User.new(username:, name: username, email: "#{username}@example.com", password: 'Passw0rd!')
      user.skip_confirmation!
      user.assign_admin_roles(super_admin:, can_create_team: false, panels:)
      user.save!
      user
    end

    test 'a user with the sidekiq panel opens the dashboard' do
      sign_in create_user('sidekiq-admin', panels: %i[sidekiq])
      get '/admin/sidekiq'

      assert_response :success
      assert_includes response.body, 'Sidekiq'
    end

    test 'a super admin opens the dashboard' do
      sign_in create_user('sidekiq-super', super_admin: true)
      get '/admin/sidekiq/queues'

      assert_response :success
    end

    test 'an admin of another panel does not reach the dashboard' do
      sign_in create_user('sidekiq-users', panels: %i[users])
      get '/admin/sidekiq'

      assert_response :not_found
    end

    test 'a regular user and an anonymous visitor do not reach the dashboard' do
      get '/admin/sidekiq'
      assert_response :not_found

      sign_in create_user('sidekiq-member')
      get '/admin/sidekiq'
      assert_response :not_found
    end
  end
end
