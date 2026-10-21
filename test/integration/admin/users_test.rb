# frozen_string_literal: true

require_relative '../../test_helper'

# The admin user panel (/admin/users): list / search, create, edit, block,
# activate and remove. Role assignment is covered by admin/panels_test.rb.
# Every case acts on users it creates; the seeded accounts are only used to
# sign in (administrator) and are never changed.
class AdminUsersIntegrationTest < IntegrationTests::TestCase
  def new_user(prefix = 'itest-admin-user') = IntegrationTests::Fixtures.create_user(prefix)

  def log_in(login, password)
    post '/login', params: { user: { email: login, password: } }
  end

  # The search box echoes q, so rows are matched by their @username caption
  def assert_listed(user, count = 1, msg = nil)
    assert_select "span[title='@#{user.username}']", { count: }, msg
  end

  def test_list_and_search_users
    target = new_user('itest-admin-find')
    sign_in administrator

    get '/admin/users'
    assert_response :success

    get '/admin/users', params: { q: target.username }
    assert_response :success
    assert_listed target

    get '/admin/users', params: { q: target.email }
    assert_listed target

    get '/admin/users', params: { q: "no-such-user-#{SecureRandom.hex(3)}" }
    assert_response :success
    assert_listed target, 0

    target.block!
    get '/admin/users', params: { q: target.username, state: 'active' }
    assert_listed target, 0, 'the state filter hides blocked users'
    get '/admin/users', params: { q: target.username, state: 'blocked' }
    assert_listed target
  end

  def test_create_a_user
    sign_in administrator
    get '/admin/users/new'
    assert_response :success

    username = "itest-admin-new-#{SecureRandom.hex(3)}"
    post '/admin/users', params: { user: { username:, email: "#{username}@example.com", password: 'Itest-Passw0rd' } }
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.created', name: username), flash[:notice]

    user = User.find_by!(username:)
    assert_equal username, user.name, 'the name defaults to the username'
    assert user.confirmed?, 'admin-created accounts need no email confirmation'
    assert user.need_change_password, 'the user must change the admin-chosen password'
    refute user.admin_role?

    # The new account signs in with the chosen password
    delete '/logout'
    log_in(username, 'Itest-Passw0rd')
    assert_response :redirect
    refute_equal '/login', URI(response.location).path, 'the password is accepted'
  end

  def test_create_rejects_invalid_input
    taken = new_user('itest-admin-taken')
    sign_in administrator

    assert_no_difference -> { User.count } do
      post '/admin/users', params: { user: { username: taken.username, email: "new-#{SecureRandom.hex(3)}@example.com",
                                             password: 'Itest-Passw0rd' } }
      assert_response :unprocessable_entity

      post '/admin/users', params: { user: { username: "itest-admin-dup-#{SecureRandom.hex(3)}", email: taken.email,
                                             password: 'Itest-Passw0rd' } }
      assert_response :unprocessable_entity

      post '/admin/users', params: { user: { username: '', email: "blank-#{SecureRandom.hex(3)}@example.com",
                                             password: 'Itest-Passw0rd' } }
      assert_response :unprocessable_entity
    end
  end

  def test_edit_name_and_reset_password
    user = new_user('itest-admin-edit')
    sign_in administrator

    get "/admin/users/#{user.id}/edit"
    assert_response :success

    patch "/admin/users/#{user.id}", params: { user: { username: user.username, name: 'Itest Renamed', password: 'Itest-Reset0' } }
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.updated', name: user.username), flash[:notice]
    user.reload
    assert_equal 'Itest Renamed', user.name
    assert user.valid_password?('Itest-Reset0')
    assert user.need_change_password, 'a reset password must be changed at the next sign-in'

    # A blank password keeps the current one
    patch "/admin/users/#{user.id}", params: { user: { username: user.username, name: 'Itest Again', password: '' } }
    assert_redirected_to '/admin/users'
    assert user.reload.valid_password?('Itest-Reset0')

    other = new_user('itest-admin-edit-other')
    patch "/admin/users/#{user.id}", params: { user: { username: other.username, name: 'x' } }
    assert_response :unprocessable_entity
    assert_equal 'Itest Again', user.reload.name

    get '/admin/users/0/edit'
    assert_response :not_found
  end

  def test_block_and_activate
    user = new_user('itest-admin-block')
    user_token = token_for(user)
    assert_equal 200, api_get('/user', token: user_token).status

    sign_in administrator
    patch "/admin/users/#{user.id}/block"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.blocked', name: user.username), flash[:notice]
    assert user.reload.blocked?

    assert_equal 401, api_get('/user', token: user_token).status, 'tokens of a blocked user are refused'

    delete '/logout'
    log_in(user.username, User::INITIAL_PASSWORD)
    assert_equal I18n.t('devise.failure.blocked'), flash[:alert]
    get "/#{user.username}/settings"
    assert_redirected_to '/login'

    sign_in administrator
    patch "/admin/users/#{user.id}/activate"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.activated', name: user.username), flash[:notice]
    assert user.reload.active?
    assert_equal 200, api_get('/user', token: user_token).status

    delete '/logout'
    log_in(user.username, User::INITIAL_PASSWORD)
    get "/#{user.username}/settings"
    assert_response :success
  end

  def test_an_admin_cannot_block_or_remove_themselves
    admin = new_user('itest-admin-self')
    admin.assign_admin_roles(super_admin: false, can_create_team: false, panels: %i[users])
    admin.save!
    sign_in admin

    patch "/admin/users/#{admin.id}/block"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.self'), flash[:alert]
    delete "/admin/users/#{admin.id}"
    assert_equal I18n.t('admin.users.flash.self'), flash[:alert]
    assert admin.reload.active?
  end

  def test_a_users_admin_cannot_block_or_remove_a_super_admin
    admin = new_user('itest-admin-panel')
    admin.assign_admin_roles(super_admin: false, can_create_team: false, panels: %i[users])
    admin.save!
    super_admin = new_user('itest-admin-super')
    super_admin.assign_admin_roles(super_admin: true, can_create_team: false)
    super_admin.save!
    sign_in admin

    patch "/admin/users/#{super_admin.id}/block"
    assert_equal I18n.t('admin.users.flash.super_admin_only', name: super_admin.username), flash[:alert]
    delete "/admin/users/#{super_admin.id}"
    assert_equal I18n.t('admin.users.flash.super_admin_only', name: super_admin.username), flash[:alert]
    assert super_admin.reload.active?
  end

  def test_remove_anonymizes_the_user_and_drops_their_namespace
    user = new_user('itest-admin-remove')
    username = user.username
    repo = IntegrationTests::Fixtures.create_repo(user, path: 'itest-removed-repo', user:)
    pull = IntegrationTests::Fixtures.pull_request(repo, user:, title: 'itest pull of a removed user')

    sign_in administrator
    delete "/admin/users/#{user.id}"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.removed', name: username), flash[:notice]

    # User::DestroyJob runs inline in the suite
    user.reload
    assert user.removed?
    assert user.username.end_with?('.del'), user.username
    assert user.email.end_with?('.del'), user.email
    refute Namespace.exists?(path: username), 'the personal namespace is gone'
    refute Repo.exists?(repo.id), 'repos of the personal namespace go with it'
    refute PullRequest.exists?(pull.id), 'pull requests of those repos go too'

    get "/admin/users/#{user.id}/edit"
    assert_response :not_found, 'removed users leave the panel'
    delete "/admin/users/#{user.id}"
    assert_response :not_found
  end

  def test_a_team_owner_cannot_be_removed
    owner = new_user('itest-admin-owner')
    team = IntegrationTests::Fixtures.create_team('itest-admin-owned')
    team.update!(owner_id: owner.id)

    sign_in administrator
    delete "/admin/users/#{owner.id}"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.owns_team', name: owner.username), flash[:alert]
    assert owner.reload.active?
  ensure
    team&.update!(owner_id: administrator.id)
  end

  def test_users_without_the_panel_are_rejected
    user = new_user('itest-admin-target')
    sign_in new_user('itest-admin-plain')

    requests = [
      [ :get,    '/admin/users' ],
      [ :get,    '/admin/users/new' ],
      [ :post,   '/admin/users', { user: { username: "itest-admin-x-#{SecureRandom.hex(3)}", email: 'x@example.com', password: 'Itest-Passw0rd' } } ],
      [ :get,    "/admin/users/#{user.id}/edit" ],
      [ :patch,  "/admin/users/#{user.id}", { user: { username: user.username, name: 'hijacked' } } ],
      [ :patch,  "/admin/users/#{user.id}/block" ],
      [ :patch,  "/admin/users/#{user.id}/activate" ],
      [ :delete, "/admin/users/#{user.id}" ]
    ]
    requests.each do |verb, path, params|
      public_send(verb, path, params:)
      assert_response :not_found, "#{verb.upcase} #{path}"
    end

    user.reload
    assert user.active?
    refute_equal 'hijacked', user.name
  end
end
