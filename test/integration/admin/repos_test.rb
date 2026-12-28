# frozen_string_literal: true

require_relative '../../test_helper'

# The admin Repositories panel (/admin/repos): the panel bit, list / filters,
# and archive, visibility, transfer and delete on repositories the signed-in
# admin does not own. Every case acts on repositories it creates.
class AdminReposIntegrationTest < IntegrationTests::TestCase
  def repo_owner = @repo_owner ||= IntegrationTests::Fixtures.create_user('itest-admin-repo-owner')

  def new_repo(prefix = 'itest-admin-repo')
    IntegrationTests::Fixtures.create_repo(repo_owner, path: "#{prefix}-#{SecureRandom.hex(3)}", user: repo_owner)
  end

  # An account holding only the given admin panels
  def panel_admin(*panels)
    IntegrationTests::Fixtures.create_user('itest-admin-repos').tap do |user|
      user.assign_admin_roles(super_admin: false, can_create_team: false, panels:)
      user.save!
    end
  end

  def test_the_panel_needs_its_own_bit
    repo = new_repo
    sign_in panel_admin(:users)
    get '/admin/repos'
    assert_response :not_found
    get "/admin/repos/#{repo.id}"
    assert_response :not_found

    sign_in panel_admin(:repositories)
    get '/admin'
    assert_select "a[href='/admin/repos']"
    get '/admin/repos'
    assert_response :success
  end

  def test_list_search_and_filters
    repo = new_repo('itest-admin-find')
    sign_in panel_admin(:repositories)

    get '/admin/repos', params: { q: repo.path }
    assert_response :success
    assert_select "a[href='/admin/repos/#{repo.id}']", text: repo.path_with_namespace

    get '/admin/repos', params: { q: repo.path, kind: 'team' }
    assert_select "a[href='/admin/repos/#{repo.id}']", 0, 'a personal repo is not a team repo'
    get '/admin/repos', params: { q: repo.path, kind: 'personal', visibility: 'private', state: 'active' }
    assert_select "a[href='/admin/repos/#{repo.id}']", text: repo.path_with_namespace

    get '/admin/repos', params: { q: repo.path, state: 'archived' }
    assert_select "a[href='/admin/repos/#{repo.id}']", 0
  end

  def test_archive_and_change_visibility_of_someone_elses_repo
    repo = new_repo
    sign_in panel_admin(:repositories)

    get "/admin/repos/#{repo.id}"
    assert_response :success

    patch "/admin/repos/#{repo.id}/archive", params: { repo: { archived: true } }
    assert_redirected_to "/admin/repos/#{repo.id}"
    assert repo.reload.archived?
    patch "/admin/repos/#{repo.id}/archive", params: { repo: { archived: false } }
    refute repo.reload.archived?

    patch "/admin/repos/#{repo.id}/visibility", params: { repo: { visibility: 'public' } }
    assert_redirected_to "/admin/repos/#{repo.id}"
    assert repo.reload.visibility_public?, 'admins change visibility without owning the namespace'
  end

  def test_transfer_needs_the_typed_name_and_changes_the_owner
    repo = new_repo
    new_owner = IntegrationTests::Fixtures.create_user('itest-admin-repo-target')
    sign_in panel_admin(:repositories)

    post "/admin/repos/#{repo.id}/transfer", params: { target_namespace: new_owner.username, confirm_name: 'wrong' }
    assert_equal I18n.t('repos.settings.danger.name_mismatch'), flash[:alert]
    assert_equal repo_owner.namespace.id, repo.reload.namespace_id

    post "/admin/repos/#{repo.id}/transfer", params: { target_namespace: new_owner.username,
                                                       confirm_name: repo.path_with_namespace }
    assert_redirected_to "/admin/repos/#{repo.id}"
    repo.reload
    assert_equal new_owner.namespace.id, repo.namespace_id
    assert_equal new_owner, repo.owner, 'the target namespace owner owns the repo'

    post "/admin/repos/#{repo.id}/transfer", params: { target_namespace: "no-such-ns-#{SecureRandom.hex(3)}",
                                                       confirm_name: repo.path_with_namespace }
    assert_equal I18n.t('repos.transfer.errors.namespace_missing'), flash[:alert]
  end

  def test_delete_needs_the_typed_name
    repo = new_repo
    sign_in panel_admin(:repositories)

    delete "/admin/repos/#{repo.id}", params: { confirm_name: 'wrong' }
    assert_equal I18n.t('repos.settings.danger.name_mismatch'), flash[:alert]
    assert Repo.exists?(repo.id)

    delete "/admin/repos/#{repo.id}", params: { confirm_name: repo.path_with_namespace }
    assert_redirected_to '/admin/repos'
    refute Repo.exists?(repo.id)
  end

  def test_manual_backup_is_queued_once
    repo = new_repo
    sign_in panel_admin(:repositories)
    handed = capture_enqueues(Git::ManualRepoBackupJob)
    admin_page = "/admin/repos/#{repo.id}"

    post "#{admin_page}/backup"
    assert_redirected_to admin_page
    assert_equal I18n.t('admin.repos.flash.backup_queued', name: repo.path_with_namespace), flash[:notice]
    assert_equal [ [ repo.id, 'backup' ] ], handed.map { |args| args.first(2) }

    post "#{admin_page}/backup"
    assert_equal I18n.t('admin.repos.flash.backup_busy', name: repo.path_with_namespace), flash[:alert]
    assert_equal 1, handed.size

    get admin_page
    assert_select "form[action='#{admin_page}/backup'] button[type=submit][disabled]"
  ensure
    restore_singleton_method(Git::ManualRepoBackupJob, :perform_later)
    Gitskiff::Application.config.redis_cratos.del(RepoBackups::Lock.key(repo.id), RepoBackups::ManualRun.key(repo.id))
  end

  def test_restore_needs_the_typed_name_and_a_backup
    repo = new_repo
    sign_in panel_admin(:repositories)
    handed = capture_enqueues(Git::ManualRepoBackupJob)
    admin_page = "/admin/repos/#{repo.id}"

    post "#{admin_page}/restore", params: { confirm_name: 'wrong' }
    assert_equal I18n.t('repos.settings.danger.name_mismatch'), flash[:alert]

    post "#{admin_page}/restore", params: { confirm_name: repo.path_with_namespace }
    assert_equal I18n.t('admin.repos.flash.no_backup'), flash[:alert]
    assert_empty handed

    RepoBackup.create!(repo_id: repo.id, disk_path: repo.disk_path, latest_backup_id: 'b', latest_at: Time.current,
                       base_backup_id: 'b', base_created_at: Time.current, last_status: 'ok')
    post "#{admin_page}/restore", params: { confirm_name: repo.path_with_namespace }
    assert_equal I18n.t('admin.repos.flash.restore_queued', name: repo.path_with_namespace), flash[:notice]
    assert_equal [ [ repo.id, 'restore' ] ], handed.map { |args| args.first(2) }
  ensure
    restore_singleton_method(Git::ManualRepoBackupJob, :perform_later)
    RepoBackup.where(repo_id: repo.id).delete_all
    Gitskiff::Application.config.redis_cratos.del(RepoBackups::Lock.key(repo.id), RepoBackups::ManualRun.key(repo.id))
  end

  def test_a_queued_scheduled_backup_refuses_a_manual_one
    repo = new_repo
    sign_in panel_admin(:repositories)
    assert RepoBackups::Slots.take(repo.storages, repo.id, 100)

    post "/admin/repos/#{repo.id}/backup"
    assert_equal I18n.t('admin.repos.flash.backup_busy', name: repo.path_with_namespace), flash[:alert]
    refute RepoBackups::Lock.held?(repo.id)
  ensure
    RepoBackups::Slots.release(repo.storages, repo.id)
  end
end
