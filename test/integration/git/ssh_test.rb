# frozen_string_literal: true

require_relative '../../test_helper'
require 'open3'
require 'tmpdir'

class GitSshIntegrationTest < IntegrationTests::TestCase
  def test_ssh_key_authenticates_clone_and_push
    team = IntegrationTests::Fixtures.create_team('itest-ssh', members: { alice => TeamRole::DEVELOPER })
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-ssh-repo', user: alice)

    Dir.mktmpdir('gitskiff-itest-ssh-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'itest-ssh', '-f', private_key)
      assert status.success?, "ssh-keygen failed: #{err}"
      key = alice.keys.create!(title: 'itest ssh gate key', key: File.read("#{private_key}.pub").strip)

      work = ssh_clone(repo, private_key:)
      git_commit(work, message: 'itest ssh push', files: { 'itest-ssh.txt' => "pushed over ssh\n" })
      git_push(work)

      pushed = repo.repository.blob_at(repo.default_branch, 'itest-ssh.txt')
      assert_equal "pushed over ssh\n", pushed.data
      assert_equal alice.id, key.reload.user_id
    end
  end
end
