# frozen_string_literal: true

require_relative '../../test_helper'

class GitLfsIntegrationTest < IntegrationTests::TestCase
  def lfs_user = @lfs_user ||= IntegrationTests::Fixtures.create_user('itest-lfs-git')

  def lfs_team
    @lfs_team ||= IntegrationTests::Fixtures.create_team(
      'itest-lfs-git-team', members: { lfs_user => TeamRole::DEVELOPER }
    )
  end

  def lfs_repo
    @lfs_repo ||= IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-git-repo', user: lfs_user)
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

    download_token = token_for(lfs_user, 'repo:read')
    clone_dir = Dir.mktmpdir('gitskiff-itest-lfs-clone-')
    (@working_copy_dirs ||= []) << clone_dir
    cloned = run_git('clone', '--quiet', git_url(lfs_repo, user: lfs_user, token: download_token), clone_dir,
                     env: { 'GIT_LFS_SKIP_SMUDGE' => '1' })
    assert cloned.success?, "git clone failed:\n#{cloned.output}"
    download = IntegrationTests::GitClient::WorkingCopy.new(dir: clone_dir, repo: lfs_repo, user: lfs_user)
    git(download, 'config', 'lfs.url', lfs_url(lfs_repo, user: lfs_user, token: download_token))
    git_lfs_pull(download)
    assert_equal original, File.binread(File.join(clone_dir, 'assets/data.bin'))
    assert_match(/#{oid}/, git_lfs_ls_files(download))

    blob = Repos::BlobService.new(lfs_repo, lfs_user, ref: lfs_repo.default_branch,
                                                        path: 'assets/data.bin').call
    assert blob.success?
    assert_equal true, blob.payload[:is_lfs]
    assert_nil blob.payload[:content]
    assert_equal oid, blob.payload[:lfs_oid]

    sign_in lfs_user
    get "/#{lfs_repo.path_with_namespace}/lfs/#{oid}/download"
    assert_response :redirect
    assert_match(%r{/#{Regexp.escape(oid)}\?}, response.headers['Location'])
  end
end
