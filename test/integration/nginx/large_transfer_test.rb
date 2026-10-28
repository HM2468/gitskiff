# frozen_string_literal: true

require_relative '../../test_helper'
require 'digest'

# Transfers above nginx.conf's global client_max_body_size (100m) through
# the integration nginx: the git and LFS locations lift the cap and stream
# requests unbuffered. LFS downloads leave nginx out by design (lfsd
# redirects to a pre-signed storage URL); uploads and git packs go through it.
# They move a few hundred MB, so INTEGRATION_LARGE_TRANSFERS=0 skips them.
class NginxLargeTransferIntegrationTest < IntegrationTests::TestCase
  MIB = 1024 * 1024
  # One LFS object above the 100 MiB cap
  LFS_SIZE = 110 * MIB
  # A git pack above the cap made of files below the 100 MB per-file push
  # limit (pre-receive), so only nginx's cap is exercised. Random bytes, so
  # the pack does not compress below it.
  PACK_FILES = 3
  PACK_FILE_SIZE = 40 * MIB

  setup { skip 'INTEGRATION_LARGE_TRANSFERS=0' if ENV['INTEGRATION_LARGE_TRANSFERS'] == '0' }

  def large_user = @large_user ||= IntegrationTests::Fixtures.create_user('itest-nginx-large')

  def large_team
    @large_team ||= IntegrationTests::Fixtures.create_team(
      'itest-nginx-large-team', members: { large_user => TeamRole::DEVELOPER }
    )
  end

  def large_repo(path) = IntegrationTests::Fixtures.create_repo(large_team, path:, user: administrator)

  # Written in chunks, never held in memory whole; returns its sha256
  def write_random_file(path, size)
    File.open(path, 'wb') do |file|
      (size / MIB).times { file.write(Random.bytes(MIB)) }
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
    oid = write_random_file(File.join(upload.dir, 'large.bin'), LFS_SIZE)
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
    digests = Array.new(PACK_FILES) do |index|
      name = "large-#{index}.dat"
      [ name, write_random_file(File.join(upload.dir, name), PACK_FILE_SIZE) ]
    end.to_h
    commit_all(upload, 'itest large pack')
    git_push(upload)

    cloned = git_clone(repo, user: large_user)
    digests.each do |name, digest|
      assert_equal digest, Digest::SHA256.file(File.join(cloned.dir, name)).hexdigest, name
    end
  end
end
