# frozen_string_literal: true

require_relative '../../test_helper'

# Web-only repository writes with no API v2 equivalent: read-only file
# rules, tag and release deletion, and webhook redelivery. In the team alice
# is a developer (push rights), bob a member (read only); administrator owns
# the team and so administers the repo.
class RepoWebWritesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-repo-web', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'repo-web-writes', user: administrator)
  end

  def base = "/#{repo.path_with_namespace}"

  # A fresh repository handle: the fixture's one caches its ref lists
  def find_tag(name) = Repo.find(repo.id).repository.find_tag(name)

  # --- read-only files ---------------------------------------------------------

  def test_admin_adds_and_removes_a_readonly_file_rule
    sign_in administrator
    get "#{base}/settings/readonly_files"
    assert_response :success

    post "#{base}/settings/readonly_files", params: { branch: repo.default_branch, path: 'config/locked.yml' }
    assert_response :success
    item = repo.readonly_items.find(response.parsed_body.dig('item', 'id'))
    assert_equal [ repo.default_branch, 'config/locked.yml', administrator.id ], [ item.branch, item.path, item.creator_id ]

    post "#{base}/settings/readonly_files", params: { branch: repo.default_branch, path: 'config/locked.yml' }
    assert_response :unprocessable_entity, 'the same rule cannot be added twice'

    post "#{base}/settings/readonly_files", params: { branch: repo.default_branch, path: ' ' }
    assert_response :unprocessable_entity

    delete "#{base}/settings/readonly_files/#{item.id}"
    assert_response :success
    refute ReadonlyItem.exists?(item.id)

    delete "#{base}/settings/readonly_files/#{item.id}"
    assert_response :not_found
  end

  def test_readonly_file_rules_need_repo_admin
    sign_in alice
    post "#{base}/settings/readonly_files", params: { branch: repo.default_branch, path: 'denied.txt' }
    assert_response :forbidden
    refute repo.readonly_items.exists?(path: 'denied.txt')
  end

  # --- tags and releases ---------------------------------------------------------

  def test_delete_a_tag_removes_its_release
    release = IntegrationTests::Fixtures.release(repo, user: alice)
    tag_name = release.tag_version

    sign_in bob
    delete "#{base}/tags/#{tag_name}"
    assert_response :forbidden
    assert find_tag(tag_name)

    sign_in alice
    delete "#{base}/tags/#{tag_name}"
    assert_redirected_to "#{base}/tags"
    assert_equal I18n.t('repos.tags.delete_success', name: tag_name), flash[:notice]
    assert_nil find_tag(tag_name)
    refute Release.exists?(release.id)

    delete "#{base}/tags/#{tag_name}"
    assert_redirected_to "#{base}/tags"
    assert_equal I18n.t('repos.tags.errors.not_found'), flash[:alert]
  end

  def test_delete_a_release
    release = IntegrationTests::Fixtures.release(repo, user: alice, title: 'itest web release delete')

    sign_in bob
    delete "#{base}/releases/#{release.id}"
    assert_response :forbidden
    assert Release.exists?(release.id)

    sign_in alice
    delete "#{base}/releases/#{release.id}"
    assert_redirected_to "#{base}/releases"
    refute Release.exists?(release.id)

    delete "#{base}/releases/#{release.id}"
    assert_response :not_found
  end

  # --- webhook redelivery ---------------------------------------------------------

  def test_redeliver_queues_a_copy_of_a_delivery
    sign_in administrator
    post "#{base}/settings/web_hooks", params: {
      web_hook: { title: 'itest redeliver', url: 'http://127.0.0.1:9/itest', event_keys: [ 'pull_request.created' ] }
    }
    assert_response :redirect
    hook = repo.hooks.order(:id).last or flunk('the settings form created a hook')

    post "#{base}/settings/web_hooks/#{hook.id}/test", params: { event_key: 'pull_request.created' }
    assert_response :redirect
    original = hook.deliveries.order(:id).last or flunk('the test event created a delivery')

    sign_in alice
    post "#{base}/settings/web_hooks/#{hook.id}/deliveries/#{original.id}/redeliver"
    assert_response :forbidden
    assert_equal 1, hook.deliveries.count

    sign_in administrator
    post "#{base}/settings/web_hooks/#{hook.id}/deliveries/#{original.id}/redeliver"
    assert_redirected_to "#{base}/settings/web_hooks/#{hook.id}/deliveries"
    copy = hook.deliveries.where.not(id: original.id).sole
    assert_equal original.notify_event_id, copy.notify_event_id
    assert_equal original.payload, copy.payload
    assert_match(/\Aredeliver-#{original.id}-/, copy.idempotency_key)
  end
end
