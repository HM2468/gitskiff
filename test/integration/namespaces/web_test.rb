# frozen_string_literal: true

require_relative '../../test_helper'

# Web-only namespace endpoints: the path availability probe of the create
# forms (GET /namespaces/check?ns=), the initial-branch update of a user or
# team namespace (PUT /namespaces/:id/update) and the user picker search
# (GET /system/users). Namespaces are built per class; the demo users are
# only ever read.
class NamespacesWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:user) { IntegrationTests::Fixtures.create_user('itest-ns') }
  shared_fixture(:other) { IntegrationTests::Fixtures.create_user('itest-ns-other') }
  shared_fixture(:manager) { IntegrationTests::Fixtures.create_user('itest-ns-manager') }
  shared_fixture(:developer) { IntegrationTests::Fixtures.create_user('itest-ns-dev') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-ns-team',
                                           members: { manager => TeamRole::MANAGER, developer => TeamRole::DEVELOPER })
  end

  CODES = Namespace::PATH_ERROR_CODE

  def availability(ns)
    get '/namespaces/check', params: { ns: }
    assert_response :success
    response.parsed_body.values_at('available', 'code')
  end

  # --- availability ----------------------------------------------------------

  def test_path_availability
    sign_in user
    assert_equal [ true, CODES[:valid_path] ], availability("itest-free-#{SecureRandom.hex(3)}")
    assert_equal [ false, CODES[:path_blank] ], availability('  ')
    assert_equal [ false, CODES[:path_format] ], availability('1-starts-with-digit')
    assert_equal [ false, CODES[:path_format] ], availability('ends-with-dash-')
    assert_equal [ false, CODES[:path_existed] ], availability(user.username.upcase), 'taken paths match case-insensitively'
    assert_equal [ false, CODES[:path_existed] ], availability(team.path)
    assert_equal [ false, CODES[:path_existed] ], availability('admin'), 'reserved top-level routes are taken'
  end

  def test_path_availability_requires_login
    get '/namespaces/check', params: { ns: 'itest-anything' }
    assert_response :redirect
  end

  # --- initial branch --------------------------------------------------------

  def update_initial_branch(namespace, branch)
    put "/namespaces/#{namespace.id}/update", params: { initial_branch: branch }, as: :json
  end

  def test_owner_updates_the_user_namespace_initial_branch
    sign_in user
    namespace = user.namespace

    update_initial_branch(namespace, 'itest-trunk')
    assert_response :success
    assert_equal({ 'id' => namespace.id, 'initial_branch' => 'itest-trunk' }, response.parsed_body)
    assert_equal 'itest-trunk', namespace.reload.initial_branch

    update_initial_branch(namespace, 'bad..branch')
    assert_response :unprocessable_entity
    assert_predicate response.parsed_body['errors'], :present?
    assert_equal 'itest-trunk', namespace.reload.initial_branch

    # HTML form posts redirect back with a flash
    put "/namespaces/#{namespace.id}/update", params: { initial_branch: 'itest-main' },
                                              headers: { 'Referer' => "/#{user.username}/settings" }
    assert_redirected_to "/#{user.username}/settings"
    assert_equal 'itest-main', namespace.reload.initial_branch
  end

  def test_other_users_cannot_update_a_user_namespace
    sign_in other
    update_initial_branch(user.namespace, 'itest-hijack')
    assert_response :forbidden
    refute_equal 'itest-hijack', user.namespace.reload.initial_branch
  end

  def test_team_namespace_needs_the_general_setting_scope
    namespace = team.namespace

    sign_in manager
    update_initial_branch(namespace, 'itest-team-trunk')
    assert_response :success
    assert_equal 'itest-team-trunk', namespace.reload.initial_branch

    sign_in developer
    update_initial_branch(namespace, 'itest-dev-branch')
    assert_response :forbidden
    assert_equal 'itest-team-trunk', namespace.reload.initial_branch
  end

  # --- user search -----------------------------------------------------------

  def test_user_search_filters_and_excludes
    user
    other
    sign_in user
    marker = user.username.split('-').last

    get '/system/users', params: { q: marker.upcase }
    assert_response :success
    body = response.parsed_body
    assert_equal [ user.id ], body['items'].map { |u| u['id'] }, 'q matches username case-insensitively'
    assert_equal 1, body['total']
    assert_equal %w[avatar_color avatar_url id name], body['items'].first.keys.sort

    get '/system/users', params: { q: 'itest-ns', exclude_ids: user.id.to_s }
    ids = response.parsed_body['items'].map { |u| u['id'] }
    assert_includes ids, other.id
    refute_includes ids, user.id

    get '/system/users', params: { q: 'itest-ns', per_page: 1 }
    assert_equal 1, response.parsed_body['items'].size
    assert_operator response.parsed_body['total'], :>=, 2
  end

  def test_user_search_requires_login
    get '/system/users', params: { q: 'demo' }
    assert_response :redirect
  end
end
