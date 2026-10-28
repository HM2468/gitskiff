# frozen_string_literal: true

require_relative '../../test_helper'
require 'digest'

# Transfers above nginx.conf's global client_max_body_size (100m) through
# the integration nginx: the git and LFS locations lift the cap and stream
# requests unbuffered. LFS downloads leave nginx out by design (lfsd
# redirects to a pre-signed storage URL); uploads and git packs go through it.
# They move a few hundred MB, so INTEGRATION_LARGE_TRANSFERS=0 skips them.
class NginxLargeTransferIntegrationTest < IntegrationTests::TestCase
  # Above the 100 MiB cap; random bytes, so the pack does not compress below it
  SIZE = 110 * 1024 * 1024
  CHUNK = 1024 * 1024

  setup { skip 'INTEGRATION_LARGE_TRANSFERS=0' if ENV['INTEGRATION_LARGE_TRANSFERS'] == '0' }

  def large_user = @large_user ||= IntegrationTests::Fixtures.create_user('itest-nginx-large')

  def large_team
    @large_team ||= IntegrationTests::Fixtures.create_team(
      'itest-nginx-large-team', members: { large_user => TeamRole::DEVELOPER }
    )
  end

  def large_repo(path) = IntegrationTests::Fixtures.create_repo(large_team, path:, user: administrator)

  # Written in chunks, never held in memory whole; returns its sha256
  def write_random_file(path)
    File.open(path, 'wb') do |file|
      (SIZE / CHUNK).times { file.write(Random.bytes(CHUNK)) }
    end
    Digest::SHA256.file(path).hexdigest
  end

  def commit_all(work, message)
    git!(work, 'add', '--all')
    git!(work, 'commit', '--quiet', '--message', message)
  end

  def test_lfs_object_above_the_body_cap_round_trips
    repo = large_repo('itest-nginx-large-lfs')
    upload = git_clone(repo, user: large_user)
    git_lfs_track(upload, '*.bin')
    oid = write_random_file(File.join(upload.dir, 'large.bin'))
    commit_all(upload, 'itest large lfs object')
    git_push(upload)
    assert_equal oid, Repos::LfsObjectsService.new(repo).list.fetch('objects').first.fetch('oid')

    download = git_clone(repo, user: large_user)
    git!(download, 'lfs', 'install', '--local')
    git_lfs_pull(download)
    assert_equal oid, Digest::SHA256.file(File.join(download.dir, 'large.bin')).hexdigest
  end

  def test_git_pack_above_the_body_cap_is_pushed_and_cloned
    repo = large_repo('itest-nginx-large-pack')
    upload = git_clone(repo, user: large_user)
    digest = write_random_file(File.join(upload.dir, 'large.dat'))
    commit_all(upload, 'itest large pack')
    git_push(upload)

    cloned = git_clone(repo, user: large_user)
    assert_equal digest, Digest::SHA256.file(File.join(cloned.dir, 'large.dat')).hexdigest
  end
end
