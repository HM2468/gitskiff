# frozen_string_literal: true

require_relative '../../test_helper'

# Web file editing: the new-file form, the blob editor (edit + preview) and
# file uploads. Every write goes through the Repos::Filex services, so the
# cases assert on the commit it leaves in the repository. In the team alice
# is a developer (push rights), bob a member (read only).
class RepoWebEditIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-web-edit', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'repo-web-edit', user: administrator,
                                                 files: { 'docs/edit-me.txt' => "v1\n" })
  end

  # The add-README action only shows on a non-empty tree without a README
  # (an empty repo gets the setup page), so the initial README is removed
  shared_fixture(:repo_without_readme) do
    IntegrationTests::Fixtures.create_repo(team, path: 'repo-web-edit-no-readme', user: administrator).tap do |r|
      IntegrationTests::Fixtures.commit(r.reload, branch: r.default_branch, user: administrator,
                                                  files: [ { method: 'remove', path: 'README.md' },
                                                           { method: 'add', path: 'docs/keep.txt', content: "keep\n" } ],
                                                  message: 'itest: drop README')
    end
  end

  def base = "/#{repo.path_with_namespace}"

  # A fresh repository handle: the fixture's one caches its refs
  def repository = Repo.find(repo.id).repository

  def file_at(branch, path)
    head = repository.commit(branch) or return nil
    repository.blob_at(head.id, path)&.data
  end

  def head_message(branch) = repository.commit(branch).message.strip

  def blob_id(branch, path) = repository.blob_at(repository.commit(branch).id, path).id

  # A branch of its own off the default branch, so cases never race on it
  def own_branch(prefix)
    name = "#{prefix}-#{SecureRandom.hex(3)}"
    IntegrationTests::Fixtures.branch(repo, name:)
    name
  end

  # --- new file ------------------------------------------------------------

  def test_missing_readme_action_opens_prefilled_editor
    sign_in alice
    get "/#{repo_without_readme.path_with_namespace}"
    assert_response :success
    action = repo_new_file_path(team.path, repo_without_readme.path, ref: repo_without_readme.default_branch,
                                                                     file_path: 'README.md')
    assert_select 'a[href=?]', action, text: I18n.t('repos.show.create_readme')

    branch = own_branch('itest-readme')
    get "#{base}/new_file", params: { ref: branch, file_path: 'README.md' }
    assert_response :success
    assert_select 'input[name="file_path"][value="README.md"]'
    assert_select 'input[name="branch_name"][value=?]', branch
    assert_select '[data-code-editor-filename-value="README.md"]'
    assert_select 'textarea[name="file_content"]' do |elements|
      assert_equal repo.init_readme_content(I18n.locale.to_s), elements.first.content
    end
  end

  def test_new_file_form_creates_a_commit
    branch = own_branch('itest-new-file')
    sign_in alice
    get "#{base}/new_file"
    assert_response :success
    assert_select 'textarea[name="file_content"]', text: ''

    post "#{base}/files", params: { file_path: 'docs/new.md', file_content: "hello\r\nweb\r\n",
                                    commit_message: 'itest: add via web', branch_name: branch }
    assert_response :redirect
    assert_match %r{/blob/[0-9a-f]+}, response.location
    assert_equal I18n.t('repos.blob.create_success'), flash[:notice]
    assert_equal "hello\nweb\n", file_at(branch, 'docs/new.md'), 'CRLF is normalised to LF'
    assert_equal 'itest: add via web', head_message(branch)

    post "#{base}/files", params: { file_path: '', file_content: 'x', commit_message: 'itest: blank path',
                                    branch_name: branch }
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.filex.errors.empty_file_path'), flash[:alert]
    assert_select 'textarea[name="file_content"]', text: 'x'
  end

  def test_new_file_and_upload_need_push_rights
    sign_in bob
    get "#{base}/new_file"
    assert_response :forbidden
    get "#{base}/upload_files"
    assert_response :forbidden

    post "#{base}/files", params: { file_path: 'denied.md', file_content: 'x', commit_message: 'itest: denied',
                                    branch_name: repo.default_branch }
    assert_response :forbidden
    assert_nil file_at(repo.default_branch, 'denied.md')
  end

  # --- edit + preview --------------------------------------------------------

  def test_edit_a_file_and_preview
    branch = own_branch('itest-edit')
    blob = blob_id(branch, 'docs/edit-me.txt')
    sign_in alice
    get "#{base}/blob/#{blob}/edit", params: { ref: branch, path: 'docs/edit-me.txt' }
    assert_response :success

    post "#{base}/blob/#{blob}/preview", params: { filename: 'x.rb', content: "def itest; '<b>'; end\n" }
    assert_response :success
    assert_select '.blob-code-view .highlight'
    refute_includes response.body, '<b>', 'previewed code is escaped'

    last = repository.last_commit_for_path(branch, 'docs/edit-me.txt').sha
    patch "#{base}/blob/#{blob}", params: { file_path: 'docs/edit-me.txt', file_content: "v2\n",
                                            commit_message: 'itest: edit via web', last_commit_sha: last,
                                            branch_name: branch }
    assert_response :redirect
    assert_equal I18n.t('repos.blob.update_success'), flash[:notice]
    assert_equal "v2\n", file_at(branch, 'docs/edit-me.txt')
    assert_equal 'itest: edit via web', head_message(branch)

    # The editor still holds the old last-commit sha: the save is stale
    patch "#{base}/blob/#{blob}", params: { file_path: 'docs/edit-me.txt', file_content: "v3\n",
                                            commit_message: 'itest: stale edit', last_commit_sha: last,
                                            branch_name: branch }
    assert_redirected_to %r{/blob/#{blob}/edit}
    assert_equal I18n.t('repos.filex.errors.stale_content'), flash[:alert]
    assert_equal "v2\n", file_at(branch, 'docs/edit-me.txt')
  end

  def test_edit_without_push_rights_is_rejected
    blob = blob_id(repo.default_branch, 'docs/edit-me.txt')
    sign_in bob
    patch "#{base}/blob/#{blob}", params: { file_path: 'docs/edit-me.txt', file_content: "bob\n",
                                            commit_message: 'itest: bob edit', branch_name: repo.default_branch }
    assert_redirected_to %r{/blob/#{blob}/edit}
    assert_equal I18n.t('repos.commits.errors.no_push_permission'), flash[:alert]
    assert_equal "v1\n", file_at(repo.default_branch, 'docs/edit-me.txt')
  end

  # The policy stays, so it protects a branch of its own
  def test_protected_branch_rejects_web_edits
    branch = own_branch('itest-frozen')
    policy = BranchProtectionPolicy.create!(repo:, name: "itest #{branch}", push_permission: 'no_one',
                                            created_by_id: administrator.id)
    policy.targets.create!(repo:, target_type: 'exact', pattern: branch)
    blob = blob_id(branch, 'docs/edit-me.txt')

    sign_in alice
    patch "#{base}/blob/#{blob}", params: { file_path: 'docs/edit-me.txt', file_content: "frozen\n",
                                            commit_message: 'itest: frozen edit', branch_name: branch }
    assert_equal I18n.t('repos.commits.errors.no_push_permission'), flash[:alert]

    post "#{base}/files", params: { file_path: 'frozen.md', file_content: 'x', commit_message: 'itest: frozen add',
                                    branch_name: branch }
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.commits.errors.no_push_permission'), flash[:alert]
    assert_equal "v1\n", file_at(branch, 'docs/edit-me.txt')
    assert_nil file_at(branch, 'frozen.md')
  end

  # --- upload ------------------------------------------------------------------

  def test_upload_files_commits_staged_files
    branch = own_branch('itest-upload')
    sign_in alice
    get "#{base}/upload_files"
    assert_response :success

    # Staging schedules Files::CleanupUploadsJob an hour out, through
    # set(wait:).perform_later — the lane's inline Sidekiq would run the
    # cleanup before the files are committed. What the requests hand over is
    # recorded instead: one cleanup for the whole staging session
    scheduled = capture_configured_enqueues(Files::CleanupUploadsJob)
    ids = %w[a b].map do |name|
      post '/uploads/stage', params: { file: upload_file("upload #{name}\n", filename: "itest-#{name}.txt",
                                                             content_type: 'text/plain'),
                                       repo_path: repo.path_with_namespace }
      assert_response :created
      response.parsed_body['id']
    end
    assert_equal [ [ alice.id, 'Repo', repo.id ] ], scheduled

    post "#{base}/upload_files", params: { attach_file_ids: ids, branch_name: branch,
                                           commit_message: 'itest: upload via web' }
    assert_redirected_to base
    assert_equal I18n.t('repos.blob.upload_success', count: 2), flash[:notice]
    assert_equal [ "upload a\n", "upload b\n" ], %w[a b].map { |n| file_at(branch, "itest-#{n}.txt") }
    assert_equal 'itest: upload via web', head_message(branch)

    post "#{base}/upload_files", params: { branch_name: branch }
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.blob.upload_no_files'), flash[:alert]
  ensure
    restore_singleton_method(Files::CleanupUploadsJob, :set)
  end
end
