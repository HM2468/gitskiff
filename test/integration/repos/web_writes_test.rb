# frozen_string_literal: true

require_relative '../../test_helper'

# Web-only repository writes with no API v2 equivalent: read-only file
# rules, tag and release deletion, and webhook redelivery. In the team alice
# is a developer (Repo Developer: pushes, manages her own releases), bob a
# member (Repo Viewer: read only), dave a maintainer (Repo Maintainer:
# somebody else's releases too); administrator owns the team and so
# administers the repo.
class RepoWebWritesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:maintainer) { IntegrationTests::Fixtures.create_user('itest-repo-web-maintainer') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-repo-web',
      members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER, maintainer => TeamRole::MAINTAINER }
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

  # Rules apply to every repository, personal ones included (they used to be
  # limited to team repositories)
  def test_readonly_file_rules_block_web_edits_and_merges_in_a_personal_repo
    owner = IntegrationTests::Fixtures.create_user('itest-readonly')
    personal = IntegrationTests::Fixtures.create_repo(owner, path: 'readonly-personal', user: owner,
                                                             files: { 'locked.txt' => "v1\n" })
    source = "itest-readonly-#{SecureRandom.hex(3)}"
    IntegrationTests::Fixtures.commit(personal, branch: source, user: owner, message: 'itest: touch locked file',
                                                files: [ { method: 'update', path: 'locked.txt', content: "v2\n" } ])
    pull = Repos::PullRequests::CreateService.new(
      personal, owner, { title: 'itest readonly merge', source_branch: source, target_branch: personal.default_branch }
    ).call
    assert pull.persisted?, -> { pull.errors.full_messages.to_sentence }

    # Rules only take effect while the feature toggle is on
    personal.update!(readonly_enabled: true)
    sign_in owner
    post "/#{personal.path_with_namespace}/settings/readonly_files",
         params: { branch: personal.default_branch, path: 'locked.txt' }
    assert_response :success

    result = Repos::Files::CommitService.new(
      owner, personal, [ { method: 'update', path: 'locked.txt', content: "v3\n" } ],
      { branch: personal.default_branch, message: 'itest: edit locked file' }
    ).call
    assert_equal I18n.t('repos.files.errors.readonly_path', path: 'locked.txt'), result[:message]

    post "/#{personal.path_with_namespace}/pull/#{pull.iid}/merge", params: { merge_type: 'merge' }
    assert_equal I18n.t('repos.pull_requests.errors.readonly_items_modified'), flash[:alert]
    refute pull.reload.merged?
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

  def test_create_and_edit_a_release_from_the_web_forms
    tag_name = "itest-web-release-#{SecureRandom.hex(3)}"

    sign_in alice
    get "#{base}/releases/new"
    assert_response :success

    post "#{base}/releases", params: { release: {
      tag_version: tag_name, ref: repo.default_branch, title: 'itest web release', description: 'itest notes'
    } }
    assert_redirected_to "#{base}/releases"
    assert_equal I18n.t('repos.releases.create_success', name: 'itest web release'), flash[:notice]
    release = repo.releases.find_by!(tag_version: tag_name)
    assert_equal [ 'itest web release', 'itest notes', alice.id ], [ release.title, release.description, release.author_id ]
    assert find_tag(tag_name), 'the release created its tag from the ref'

    post "#{base}/releases", params: { release: { tag_version: tag_name, ref: repo.default_branch, title: 'itest dup' } }
    assert_response :unprocessable_entity, 'one release per tag'
    refute repo.releases.exists?(title: 'itest dup')

    get "#{base}/releases/#{release.id}/edit"
    assert_response :success

    # The edit form posts tag_version / ref back as hidden fields
    patch "#{base}/releases/#{release.id}", params: { release: {
      tag_version: tag_name, ref: release.ref, title: 'itest web release edited', description: 'itest new notes'
    } }
    assert_redirected_to "#{base}/releases"
    assert_equal I18n.t('repos.releases.update_success', name: 'itest web release edited'), flash[:notice]
    assert_equal [ 'itest web release edited', 'itest new notes' ], release.reload.values_at(:title, :description)

    get "#{base}/releases/#{release.id}"
    assert_response :success
    assert_includes response.body, 'itest web release edited'
  end

  # /attachments (AttachmentsController) uploads straight to MinIO and hands
  # back an AttachFile id; the release form then threads it through as
  # attach_id_array and Releases::CreateService links it to the new release.
  def test_release_attachment_upload_through_the_release_form
    sign_in alice
    post '/attachments', params: {
      file: upload_file('itest release notes', filename: 'itest-release.txt', content_type: 'text/plain'),
      target_type: 'Release', repo_path: repo.path_with_namespace
    }
    assert_response :created
    attach_id = response.parsed_body['id']

    tag_name = "itest-web-release-attach-#{SecureRandom.hex(3)}"
    post "#{base}/releases", params: {
      release: { tag_version: tag_name, ref: repo.default_branch, title: 'itest web release with attachment',
                 description: 'itest notes' },
      attach_id_array: [ attach_id ]
    }
    assert_redirected_to "#{base}/releases"
    release = repo.releases.find_by!(tag_version: tag_name)

    attach = AttachFile.find(attach_id)
    assert_equal [ 'Release', release.id ], [ attach.attachable_type, attach.attachable_id ]

    get "#{base}/releases/#{release.id}"
    assert_response :success
    assert_includes response.body, 'itest-release.txt'
  end

  # Creating a release and deleting any tag need Repo Developer; editing or
  # deleting a release is for its author among developers, and for Repo
  # Maintainer and above
  def test_release_forms_follow_the_repository_role
    release = IntegrationTests::Fixtures.release(repo, user: alice, title: 'itest web release reader')

    sign_in bob
    get "#{base}/releases/new"
    assert_response :forbidden
    post "#{base}/releases", params: { release: { tag_version: "itest-denied-#{SecureRandom.hex(3)}",
                                                  ref: repo.default_branch, title: 'itest denied' } }
    assert_response :forbidden
    refute repo.releases.exists?(title: 'itest denied')

    get "#{base}/releases/#{release.id}/edit"
    assert_response :forbidden
    patch "#{base}/releases/#{release.id}", params: { release: { tag_version: release.tag_version, title: 'itest hijacked' } }
    assert_response :forbidden
    assert_equal 'itest web release reader', release.reload.title
  end

  def test_deleting_somebody_elses_release_needs_maintainer
    release = IntegrationTests::Fixtures.release(repo, user: administrator, title: 'itest web release other')

    sign_in alice
    get "#{base}/releases/#{release.id}/edit"
    assert_response :forbidden, "Repo Developer: somebody else's release"
    delete "#{base}/releases/#{release.id}"
    assert_response :forbidden
    assert Release.exists?(release.id)

    sign_in maintainer
    get "#{base}/releases/#{release.id}/edit"
    assert_response :success
    delete "#{base}/releases/#{release.id}"
    assert_redirected_to "#{base}/releases"
    refute Release.exists?(release.id)
  end

  # --- webhook redelivery ---------------------------------------------------------

  def test_redeliver_queues_a_copy_of_a_delivery
    sign_in administrator
    # Saved past the blocker, so the test delivery is skipped instead of sent
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }
    begin
      post "#{base}/settings/web_hooks", params: {
        web_hook: { title: 'itest redeliver', url: 'http://127.0.0.1:9/itest', event_keys: [ 'pull_request.created' ] }
      }
    ensure
      restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    end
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
