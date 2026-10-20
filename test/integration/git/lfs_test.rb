# frozen_string_literal: true

require_relative '../../test_helper'
require 'digest'

class GitLfsIntegrationTest < IntegrationTests::TestCase
  def lfs_user = @lfs_user ||= IntegrationTests::Fixtures.create_user('itest-lfs-git')

  def lfs_team
    @lfs_team ||= IntegrationTests::Fixtures.create_team(
      'itest-lfs-git-team', members: { lfs_user => TeamRole::DEVELOPER }
    )
  end

  def lfs_repo
    @lfs_repo ||= IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-git-repo', user: administrator)
  end

  def test_lfs_push_stores_pointer_and_object_then_clone_downloads_content
    original = SecureRandom.random_bytes(8192)
    upload_token = token_for(lfs_user, 'repo:write')
    upload = git_clone(lfs_repo, user: lfs_user, token: upload_token)
    git(upload, 'config', 'lfs.url', lfs_url(lfs_repo, user: lfs_user, token: upload_token))
    git_lfs_track(upload, '*.bin')
    git_commit(upload, message: 'itest lfs upload', files: { 'assets/data.bin' => original })
    git_push(upload)

    pointer = lfs_repo.repository.blob_at(lfs_repo.default_branch, 'assets/data.bin')
    assert_match(/\Aversion https:\/\/git-lfs\.github\.com\/spec\/v1\n/, pointer.data)
    oid = pointer.data[/oid sha256:([0-9a-f]{64})/, 1]
    assert_equal Digest::SHA256.hexdigest(original), oid

    listed = Repos::LfsObjectsService.new(lfs_repo).list
    assert_equal 1, listed.fetch('total')
    assert_equal oid, listed.fetch('objects').first.fetch('oid')
    assert MinioClient.new.object_exists?("#{Gitskiff.config.minio.buckets['lfs']}/#{oid}")

    sign_in administrator
    get "/#{lfs_repo.path_with_namespace}/settings/lfs_files"
    assert_response :success
    assert_includes response.body, oid
    assert_includes response.body, 'assets/data.bin'

    sign_in lfs_user
    get "/#{lfs_repo.path_with_namespace}/settings/lfs_files"
    assert_response :forbidden

    second_repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-dedup-repo', user: lfs_user)
    second_token = token_for(lfs_user, 'repo:write')
    second_upload = git_clone(second_repo, user: lfs_user, token: second_token)
    git(second_upload, 'config', 'lfs.url', lfs_url(second_repo, user: lfs_user, token: second_token))
    git_lfs_track(second_upload, '*.bin')
    git_commit(second_upload, message: 'itest same lfs object', files: { 'copy.bin' => original })
    git_push(second_upload)
    assert_equal oid, Repos::LfsObjectsService.new(second_repo).list.fetch('objects').first.fetch('oid')
    assert_equal 1, Repos::LfsObjectsService.new(second_repo).list.fetch('total')

    download_token = token_for(lfs_user, 'repo:read')
    clone_dir = Dir.mktmpdir('gitskiff-itest-lfs-clone-')
    (@working_copy_dirs ||= []) << clone_dir
    cloned = run_git('clone', '--quiet', git_url(lfs_repo, user: lfs_user, token: download_token), clone_dir,
                     env: { 'GIT_LFS_SKIP_SMUDGE' => '1' })
    assert cloned.success?, "git clone failed:\n#{cloned.output}"
    download = IntegrationTests::GitClient::WorkingCopy.new(dir: clone_dir, repo: lfs_repo, user: lfs_user)
    git!(download, 'lfs', 'install', '--local')
    git(download, 'config', 'lfs.url', lfs_url(lfs_repo, user: lfs_user, token: download_token))
    lfs_pull_output = git_lfs_pull(download)
    actual = File.binread(File.join(clone_dir, 'assets/data.bin'))
    assert_equal original, actual, "LFS pull=#{lfs_pull_output.inspect}; files=#{git_lfs_ls_files(download)}; status=#{git(download, 'lfs', 'status').output}"
    assert_includes git_lfs_ls_files(download), oid[0, 10]

    blob = Repos::BlobService.new(lfs_repo, lfs_user, blob_id: pointer.id,
                                                        ref: lfs_repo.default_branch, path: 'assets/data.bin').call
    assert blob.success?
    assert_equal true, blob.payload[:is_lfs]
    assert_nil blob.payload[:content]
    assert_equal oid, blob.payload[:lfs_oid]

    api_blob = api_get("/namespaces/#{lfs_team.path}/repos/#{lfs_repo.path}/contents",
                       token: download_token, path: 'assets/data.bin', ref: lfs_repo.default_branch)
    assert_status 200, api_blob
    assert_equal({ 'oid' => oid, 'size' => original.bytesize }, api_blob.json['lfs'])

    sign_in lfs_user
    get "/#{lfs_repo.path_with_namespace}/blob/#{pointer.id}",
        params: { ref: lfs_repo.default_branch, path: 'assets/data.bin' }
    assert_response :success
    assert_includes response.body, I18n.t('repos.blob.lfs_stored')
    refute_includes response.body, pointer.data

    get "/#{lfs_repo.path_with_namespace}/lfs/#{oid}/download"
    assert_response :redirect
    assert_match(%r{/#{Regexp.escape(oid)}\?}, response.headers['Location'])

    outsider = IntegrationTests::Fixtures.create_user('itest-lfs-outsider')
    sign_in outsider
    get "/#{lfs_repo.path_with_namespace}/lfs/#{oid}/download"
    assert_response :forbidden
  end

  def test_settings_and_web_download_report_lfsd_outage_without_server_error
    repo = lfs_repo
    unavailable = Object.new
    def unavailable.list(**)
      raise Repos::LfsObjectsService::LfsServerUnavailable, 'integration outage'
    end
    def unavailable.download(*)
      raise Repos::LfsObjectsService::LfsServerUnavailable, 'integration outage'
    end

    sign_in administrator
    stub_singleton_method(Repos::LfsObjectsService, :new) { |_repo| unavailable }
    begin
      get "/#{repo.path_with_namespace}/settings/lfs_files"
      assert_response :success
      assert_includes response.body, I18n.t('repos.settings.lfs_files.server_unavailable')

      get "/#{repo.path_with_namespace}/lfs/#{'a' * 64}/download"
      assert_response :bad_gateway
    ensure
      restore_singleton_method(Repos::LfsObjectsService, :new)
    end
  end
end
