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

    new_email = "new-#{SecureRandom.hex(3)}@example.com"
    dup_username = "itest-admin-dup-#{SecureRandom.hex(3)}"
    blank_email = "blank-#{SecureRandom.hex(3)}@example.com"

    post '/admin/users', params: { user: { username: taken.username, email: new_email, password: 'Itest-Passw0rd' } }
    assert_response :unprocessable_entity

    post '/admin/users', params: { user: { username: dup_username, email: taken.email, password: 'Itest-Passw0rd' } }
    assert_response :unprocessable_entity

    post '/admin/users', params: { user: { username: '', email: blank_email, password: 'Itest-Passw0rd' } }
    assert_response :unprocessable_entity

    # Other lanes create users meanwhile, so no total is compared
    refute User.exists?(email: [ new_email, blank_email ]), 'no account was created for the rejected emails'
    refute User.exists?(username: dup_username)
    assert_equal 1, User.where(email: taken.email).count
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

  # AASM refuses the move without a word (whiny_transitions: false); the
  # panel says so instead of announcing a change that did not happen
  def test_block_and_activate_report_a_refused_move
    user = new_user('itest-admin-refused')
    sign_in administrator

    patch "/admin/users/#{user.id}/activate"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.activate_failed', name: user.username), flash[:alert]
    assert user.reload.active?

    user.block!
    patch "/admin/users/#{user.id}/block"
    assert_redirected_to '/admin/users'
    assert_equal I18n.t('admin.users.flash.block_failed', name: user.username), flash[:alert]
    assert user.reload.blocked?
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

    # Users::DestroyJob runs inline in the suite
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

  # --- role assignment on create ----------------------------------------------

  def test_create_assigns_roles_when_the_creator_is_a_super_admin
    sign_in administrator
    username = "itest-admin-role-#{SecureRandom.hex(3)}"

    post '/admin/users', params: { user: { username:, email: "#{username}@example.com", password: 'Itest-Passw0rd',
                                           super_admin: '1', panels: { users: '1' } } }
    assert_redirected_to '/admin/users'

    user = User.find_by!(username:)
    assert user.super_admin?
    assert user.admin_panel?(:users)
  end

  def test_create_ignores_role_params_from_a_non_super_admin
    admin = new_user('itest-admin-role-creator')
    admin.assign_admin_roles(super_admin: false, can_create_team: false, panels: %i[users])
    admin.save!
    sign_in admin

    username = "itest-admin-role-blocked-#{SecureRandom.hex(3)}"
    post '/admin/users', params: { user: { username:, email: "#{username}@example.com", password: 'Itest-Passw0rd',
                                           super_admin: '1', panels: { system_settings: '1' } } }
    assert_redirected_to '/admin/users'

    user = User.find_by!(username:)
    refute user.super_admin?
    refute user.admin_role?
  end

  # --- role filter -------------------------------------------------------------

  def test_role_filter
    sign_in administrator

    panel_admin = new_user('itest-admin-role-panel')
    panel_admin.assign_admin_roles(super_admin: false, can_create_team: false, panels: %i[users])
    panel_admin.save!

    creator = new_user('itest-admin-tcreator')
    creator.assign_admin_roles(super_admin: false, can_create_team: true)
    creator.save!

    plain = new_user('itest-admin-role-plain')

    get '/admin/users', params: { role: 'users', q: panel_admin.username }
    assert_listed panel_admin
    get '/admin/users', params: { role: 'users', q: plain.username }
    assert_listed plain, 0, 'a plain user has no panel bit'

    get '/admin/users', params: { role: 'team_creator', q: creator.username }
    assert_listed creator
    get '/admin/users', params: { role: 'team_creator', q: panel_admin.username }
    assert_listed panel_admin, 0, 'a panel admin is not a team creator'

    get '/admin/users', params: { role: 'super_admin', q: administrator.username }
    assert_listed administrator
    get '/admin/users', params: { role: 'super_admin', q: plain.username }
    assert_listed plain, 0
  end

  # --- paging -------------------------------------------------------------------

  def test_list_paging_uses_the_configured_page_size
    sign_in administrator
    prefix = "itest-admin-page-#{SecureRandom.hex(3)}"
    (PageSizes::PAGE_SIZE_LG + 1).times { |i| new_user("#{prefix}-#{i}") }

    get '/admin/users', params: { q: prefix }
    assert_response :success
    assert_select "span[title^='@#{prefix}']", count: PageSizes::PAGE_SIZE_LG
    assert_select 'nav[data-pagination]'

    get '/admin/users', params: { q: prefix, page: 2 }
    assert_response :success
    assert_select "span[title^='@#{prefix}']", count: 1
  end
end
