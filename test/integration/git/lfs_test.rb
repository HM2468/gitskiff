# frozen_string_literal: true

require_relative '../../test_helper'
require 'digest'
require 'net/http'
require 'open3'
require 'tmpdir'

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

  # Sizes as the LFS files page renders them
  def human_size(bytes) = ActiveSupport::NumberHelper.number_to_human_size(bytes, strip_insignificant_zeros: true)

  def with_private_key(comment)
    Dir.mktmpdir('gitskiff-itest-lfs-ssh-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', comment, '-f', private_key)
      assert status.success?, "ssh-keygen failed: #{err}"
      yield private_key, File.read("#{private_key}.pub").strip
    end
  end

  LFS_MEDIA_TYPE = 'application/vnd.git-lfs+json'

  # POST a batch request through nginx, as git-lfs does (or, with port: and
  # prefix:, straight to lfsd's internal route)
  def lfs_batch(repo, operation, username: nil, password: nil, port: NGINX_PORT, prefix: '')
    uri = URI("http://127.0.0.1:#{port}#{prefix}/#{repo.path_with_namespace}.git/info/lfs/objects/batch")
    request = Net::HTTP::Post.new(uri, 'Content-Type' => LFS_MEDIA_TYPE, 'Accept' => LFS_MEDIA_TYPE)
    request.basic_auth(username, password) if username
    request.body = { operation:, transfers: [ 'basic' ], objects: [ { oid: 'a' * 64, size: 1 } ] }.to_json
    Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
  end

  # No lfs.url anywhere: git-lfs derives <remote>.git/info/lfs from the remote,
  # as it does for users
  def test_lfs_push_stores_pointer_and_object_then_clone_downloads_content
    original = SecureRandom.random_bytes(8192)
    upload_token = token_for(lfs_user, 'repo:write')
    upload = git_clone(lfs_repo, user: lfs_user, token: upload_token)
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
    get "/#{lfs_repo.path_with_namespace}/lfs_files"
    assert_response :success
    assert_includes response.body, oid
    assert_includes response.body, 'assets/data.bin'

    sign_in lfs_user
    get "/#{lfs_repo.path_with_namespace}/lfs_files"
    assert_response :success
    assert_includes response.body, oid, 'a developer reads the list too'

    second_repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-dedup-repo', user: lfs_user)
    second_token = token_for(lfs_user, 'repo:write')
    second_upload = git_clone(second_repo, user: lfs_user, token: second_token)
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
    assert_response :not_found
  end

  # HTTPS LFS goes through nginx to http-gate, which authorizes the credentials with
  # the same /authorize/access chain as git smart HTTP (upload = push,
  # download = clone) before proxying to lfsd
  def test_https_lfs_credentials_follow_git_access
    read_token = token_for(lfs_user, 'repo:read')
    assert_equal '200', lfs_batch(lfs_repo, 'download', username: lfs_user.username, password: read_token).code
    # Like a git push: a read-only PAT does not authenticate for writes
    denied = lfs_batch(lfs_repo, 'upload', username: lfs_user.username, password: read_token)
    assert_equal '401', denied.code
    assert_equal LFS_MEDIA_TYPE, denied['Content-Type']
    assert JSON.parse(denied.body)['message'].present?

    assert_equal '200', lfs_batch(lfs_repo, 'upload', username: lfs_user.username, password: User::INITIAL_PASSWORD).code
    assert_equal '200', lfs_batch(lfs_repo, 'upload', username: lfs_user.username,
                                                       password: token_for(lfs_user, 'repo:write')).code

    wrong = lfs_batch(lfs_repo, 'download', username: lfs_user.username, password: 'not-the-password')
    assert_equal '401', wrong.code
    assert wrong['LFS-Authenticate'].present?
    anonymous = lfs_batch(lfs_repo, 'download')
    assert_equal '401', anonymous.code
    assert anonymous['WWW-Authenticate'].present?

    outsider = IntegrationTests::Fixtures.create_user('itest-lfs-https-outsider')
    assert_equal '403', lfs_batch(lfs_repo, 'download', username: outsider.username, password: User::INITIAL_PASSWORD).code
    outsider.block!
    lfs_team.team_members.create!(user: outsider, role_id: TeamRole.system(TeamRole::DEVELOPER).id, active: true)
    blocked = lfs_batch(lfs_repo, 'download', username: outsider.username, password: User::INITIAL_PASSWORD)
    assert_equal '403', blocked.code
    assert_match(/blocked/, JSON.parse(blocked.body)['message'])

    public_repo = IntegrationTests::Fixtures.create_repo(alice, path: 'itest-lfs-public', visibility: 'public')
    assert_equal '200', lfs_batch(public_repo, 'download').code
    assert_equal '401', lfs_batch(public_repo, 'upload').code
  end

  # lfsd trusts only the gates' internal signature, whatever the client sends
  def test_lfsd_rejects_requests_that_bypass_the_gate
    lfs_port = ENV.fetch('INTEGRATION_LFS_PORT', '9995').to_i
    assert_equal '401', lfs_batch(lfs_repo, 'download', username: lfs_user.username,
                                                         password: User::INITIAL_PASSWORD,
                                                         port: lfs_port, prefix: "/internal/repos/#{lfs_repo.id}").code
  end

  # Pushing past the git-lfs hook leaves a pointer without its object: the push
  # is refused until the object is uploaded
  def test_push_of_a_pointer_without_its_object_is_rejected
    token = token_for(lfs_user, 'repo:write')
    work = git_clone(lfs_repo, user: lfs_user, token:)
    git_lfs_track(work, '*.bin')
    git_commit(work, message: 'itest lfs missing object', files: { 'missing.bin' => SecureRandom.random_bytes(4096) })

    rejected = git(work, 'push', '--no-verify', 'origin', 'HEAD')
    refute rejected.success?, 'a push without the LFS object must be rejected'
    assert_includes rejected.output, 'LFS object(s) were not uploaded'

    assert git(work, 'lfs', 'push', '--all', 'origin').success?
    accepted = git(work, 'push', '--no-verify', 'origin', 'HEAD')
    assert accepted.success?, accepted.output
  end

  # A read-only PAT can pull LFS objects through real git-lfs but not push them
  def test_https_read_only_token_cannot_push_lfs_objects
    repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-https-readonly-repo', user: lfs_user)
    read_token = token_for(lfs_user, 'repo:read')
    work = git_clone(repo, user: lfs_user, token: read_token)
    git_lfs_track(work, '*.bin')
    git_commit(work, message: 'itest read-only https lfs', files: { 'denied.bin' => SecureRandom.random_bytes(512) })
    refute git(work, 'lfs', 'push', '--all', 'origin').success?, 'read-only tokens must not upload LFS objects'
    assert_equal 0, Repos::LfsObjectsService.new(repo).list.fetch('total')
  end

  # SSH remotes speak git-lfs-transfer (git-lfs 3.0+): ssh-gate authorizes
  # the key like a push / clone and pipes the session to lfsd
  def test_ssh_lfs_transfer_uploads_and_downloads_with_key_permissions
    repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-ssh-repo', user: lfs_user)
    original = SecureRandom.random_bytes(100_000)
    oid = Digest::SHA256.hexdigest(original)

    with_private_key('itest-lfs-ssh') do |private_key, public_key|
      lfs_user.keys.create!(title: 'itest lfs ssh key', key: public_key)
      upload = ssh_clone(repo, private_key:)
      git_lfs_track(upload, '*.bin')
      git_commit(upload, message: 'itest lfs over ssh', files: { 'assets/ssh.bin' => original })
      git_push(upload)
      assert_equal oid, Repos::LfsObjectsService.new(repo).list.fetch('objects').first.fetch('oid')

      download = ssh_clone(repo, private_key:)
      git!(download, 'lfs', 'install', '--local')
      git_lfs_pull(download)
      assert_equal original, File.binread(File.join(download.dir, 'assets/ssh.bin'))
    end

    member = IntegrationTests::Fixtures.create_user('itest-lfs-ssh-member')
    lfs_team.team_members.create!(user: member, role_id: TeamRole.system(TeamRole::MEMBER).id, active: true)
    with_private_key('itest-lfs-ssh-member') do |private_key, public_key|
      member.keys.create!(title: 'itest read-only lfs ssh key', key: public_key)
      work = ssh_clone(repo, private_key:)
      git!(work, 'lfs', 'install', '--local')
      git_lfs_pull(work)
      assert_equal original, File.binread(File.join(work.dir, 'assets/ssh.bin'))

      git_lfs_track(work, '*.dat')
      git_commit(work, message: 'itest read-only lfs upload', files: { 'denied.dat' => SecureRandom.random_bytes(512) })
      refute git(work, 'lfs', 'push', '--all', 'origin').success?, 'read-only members must not upload LFS objects'
      assert_equal 1, Repos::LfsObjectsService.new(repo).list.fetch('total')
    end

    with_private_key('itest-lfs-ssh-deploy') do |private_key, public_key|
      deploy_key = DeployKey.create!(title: 'itest lfs ssh deploy key', key: public_key, user_id: lfs_user.id)
      repo.repo_key_refs.create!(deploy_key:)
      work = ssh_clone(repo, private_key:)
      git!(work, 'lfs', 'install', '--local')
      git_lfs_pull(work)
      assert_equal original, File.binread(File.join(work.dir, 'assets/ssh.bin'))
    end
  end

  # The LFS files page joins lfsd's object list with the branches that still
  # reference each object: badges per branch, sizes and the header total
  def test_lfs_files_page_lists_objects_with_their_paths_branches_and_sizes
    repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-branches-repo', user: administrator)
    shared, feature_only, orphan = [ 2048, 3072, 1024 ].map { |size| SecureRandom.random_bytes(size) }
    oids = [ shared, feature_only, orphan ].map { |bytes| Digest::SHA256.hexdigest(bytes) }
    feature = "itest-lfs-feature-#{SecureRandom.hex(3)}"

    token = token_for(lfs_user, 'repo:write')
    work = git_clone(repo, user: lfs_user, token:)
    git_lfs_track(work, '*.bin')
    git_commit(work, message: 'itest lfs shared + orphan', files: { 'assets/shared.bin' => shared, 'tmp/orphan.bin' => orphan })
    # The orphan stays stored in lfsd but no branch points at it any more
    git_commit(work, message: 'itest lfs drop orphan', files: { 'tmp/orphan.bin' => nil })
    git_push(work)
    git_commit(work, branch: feature, message: 'itest lfs feature only', files: { 'feature/only.bin' => feature_only })
    git_push(work, feature)

    sign_in administrator
    get "/#{repo.path_with_namespace}/lfs_files"
    assert_response :success
    page = Nokogiri::HTML(response.body)
    assert_includes page.text, human_size(6144)
    assert_includes page.text, I18n.t('repos.lfs_files.total_objects', count: 3)

    row = ->(oid) { page.at_css("code[title='#{oid}']")&.ancestors('div.group')&.first or flunk("no row for #{oid}") }
    paths = ->(oid) { row.(oid).css('div[title]').map { |div| div['title'] } }
    badges = ->(oid) { row.(oid).css('span.max-w-40').map { |span| span['title'] }.sort }

    assert_equal [ 'assets/shared.bin' ], paths.(oids[0])
    assert_equal [ repo.default_branch, feature ].sort, badges.(oids[0])
    assert_includes row.(oids[0]).text, human_size(2048)

    assert_equal [ 'feature/only.bin' ], paths.(oids[1])
    assert_equal [ feature ], badges.(oids[1])
    assert_includes row.(oids[1]).text, human_size(3072)

    assert_empty badges.(oids[2])
    assert_includes row.(oids[2]).text, I18n.t('repos.lfs_files.path_not_on_branch')

    sign_in IntegrationTests::Fixtures.create_user('itest-lfs-page-outsider')
    get "/#{repo.path_with_namespace}/lfs_files"
    assert_response :not_found
  end

  def test_lfs_files_page_and_web_download_report_lfsd_outage_without_server_error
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
      get "/#{repo.path_with_namespace}/lfs_files"
      assert_response :success
      assert_includes response.body, I18n.t('repos.lfs_files.server_unavailable')

      get "/#{repo.path_with_namespace}/lfs/#{'a' * 64}/download"
      assert_response :bad_gateway
    ensure
      restore_singleton_method(Repos::LfsObjectsService, :new)
    end
  end

  # lfsd keys its links by repos.id: neither a team nor a repository rename
  # changes what the list and a clone hand out. (Keyed by the owner/repo path,
  # a renamed team orphaned every object of its repositories.)
  def test_team_and_repository_renames_keep_the_objects_listed_and_downloadable
    repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-rename-repo', user: administrator)
    original = SecureRandom.random_bytes(4096)
    oid = Digest::SHA256.hexdigest(original)
    work = git_clone(repo, user: lfs_user, token: token_for(lfs_user, 'repo:write'))
    git_lfs_track(work, '*.bin')
    git_commit(work, message: 'itest lfs before the renames', files: { 'assets/rename.bin' => original })
    git_push(work)
    oids = -> { Repos::LfsObjectsService.new(repo.reload).list.fetch('objects').map { |object| object['oid'] } }
    assert_equal [ oid ], oids.call

    sign_in administrator
    new_team_path = "#{lfs_team.path}-moved"
    put "/#{lfs_team.path}/settings/update_path", params: { path: new_team_path }
    assert_redirected_to "/#{new_team_path}/settings"

    new_repo_path = 'itest-lfs-renamed-repo'
    patch "/#{new_team_path}/#{repo.path}/settings/basic", params: { repo: { path: new_repo_path } }
    assert_response :redirect
    assert_equal "#{new_team_path}/#{new_repo_path}", repo.reload.path_with_namespace
    assert_equal [ oid ], oids.call

    get "/#{repo.path_with_namespace}/lfs_files"
    assert_response :success
    assert_includes response.body, oid

    clone_dir = Dir.mktmpdir('gitskiff-itest-lfs-renamed-clone-')
    (@working_copy_dirs ||= []) << clone_dir
    cloned = run_git('clone', '--quiet', git_url(repo, user: lfs_user, token: token_for(lfs_user, 'repo:read')), clone_dir,
                     env: { 'GIT_LFS_SKIP_SMUDGE' => '1' })
    assert cloned.success?, "git clone failed:\n#{cloned.output}"
    download = IntegrationTests::GitClient::WorkingCopy.new(dir: clone_dir, repo:, user: lfs_user)
    git!(download, 'lfs', 'install', '--local')
    git_lfs_pull(download)
    assert_equal original, File.binread(File.join(clone_dir, 'assets/rename.bin'))
  end

  # Deleting a repository unlinks its objects in lfsd (Lfsd::UnlinkRepoJob);
  # an object another repository still has stays
  def test_deleting_a_repository_unlinks_its_objects_only
    repo = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-destroy-repo', user: administrator)
    keeper = IntegrationTests::Fixtures.create_repo(lfs_team, path: 'itest-lfs-keeper-repo', user: administrator)
    original = SecureRandom.random_bytes(2048)
    oid = Digest::SHA256.hexdigest(original)
    [ repo, keeper ].each do |target|
      work = git_clone(target, user: lfs_user, token: token_for(lfs_user, 'repo:write'))
      git_lfs_track(work, '*.bin')
      git_commit(work, message: 'itest lfs shared before destroy', files: { 'assets/shared.bin' => original })
      git_push(work)
    end
    links = -> { Lfsd::Client.new.repo_links.fetch('repos').to_h { |entry| [ entry['repo_id'], entry['links'] ] } }
    assert_equal({ repo.id => 1, keeper.id => 1 }, links.call.slice(repo.id, keeper.id))

    result = Repos::DestroyService.new(repo, administrator).call
    assert result.success?, result.message
    assert_equal 0, links.call.fetch(repo.id, 0)
    assert_equal 1, links.call.fetch(keeper.id)
    assert_equal [ oid ], Repos::LfsObjectsService.new(keeper).list.fetch('objects').map { |object| object['oid'] }
  end
end
