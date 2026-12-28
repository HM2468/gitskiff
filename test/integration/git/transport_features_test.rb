# frozen_string_literal: true

require 'test_helper'
require 'base64'
require 'net/http'
require 'open3'
require 'socket'
require 'stringio'
require 'tmpdir'
require 'zlib'

# Transport-level git behavior across the gate→gitaly pack exchange:
# protocol v0/v1/v2, shallow and partial clones, a gzip-encoded request
# body and an aborted request. Upload-pack pack data flows between the
# gates and gitaly over a sidechannel stream multiplexed on the gRPC
# connection (PostUploadPackWithSidechannel / SSHUploadPackWithSidechannel);
# these cases pin that no client-visible transport changes on that
# carrier. See test/support/integration/git_client.rb.
class GitTransportFeaturesTest < IntegrationTests::TestCase
  # Service-written history (no git push): every case clones but never
  # pushes, so the known post-receive errors of the git lane cannot leak
  # into these results.
  shared_fixture(:repo) do
    repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-git-transport',
                                                  files: { 'transport.md' => "transport\n" })
    3.times do |i|
      IntegrationTests::Fixtures.commit(repo, branch: repo.default_branch,
                                        files: [ { method: 'add', path: "history-#{i}.md", content: "history #{i}\n" } ],
                                        message: "itest: history #{i}")
    end
    repo
  end

  def test_clone_over_protocol_v0_v1_and_v2_then_fetch
    %w[0 1 2].each do |version|
      work = git_clone_with(repo, config: { 'protocol.version' => version })
      head = git!(work, 'rev-parse', 'HEAD').strip
      assert_equal repo.repository.commit(repo.default_branch).id, head, "protocol v#{version}"

      fetch = git(work, 'fetch', 'origin')
      assert fetch.success?, "protocol v#{version}: fetch after clone failed:\n#{fetch.output}"
    end
  end

  def test_shallow_clone_with_depth_then_unshallow
    work = git_clone_with(repo, [ '--depth=1' ])
    assert_equal 'true', git!(work, 'rev-parse', '--is-shallow-repository').strip
    assert_equal 1, git!(work, 'rev-list', '--count', 'HEAD').strip.to_i

    git!(work, 'fetch', '--quiet', '--unshallow', 'origin')
    assert_equal 'false', git!(work, 'rev-parse', '--is-shallow-repository').strip
  end

  # The old streaming code carried a workaround comment for a git hang
  # with --shallow-since over HTTP; keep the case so the sidechannel path
  # proves the clone still completes.
  def test_shallow_clone_with_shallow_since
    work = git_clone_with(repo, [ '--shallow-since=1.hour.ago' ])

    assert File.exist?(File.join(work.dir, 'transport.md'))
    assert File.exist?(File.join(work.dir, 'history-2.md'))
  end

  def test_partial_clone_without_blobs_lazily_fetches
    work = git_clone_with(repo, [ '--filter=blob:none' ])
    assert_equal 'true', git!(work, 'config', 'remote.origin.promisor').strip
    assert_equal 'blob:none', git!(work, 'config', 'remote.origin.partialclonefilter').strip

    # Blobs arrive on demand: reading one triggers a lazy fetch over the
    # same transport.
    assert_equal "transport\n", git!(work, 'cat-file', '-p', 'HEAD:transport.md')
  end

  # git gzips the upload-pack request body once it grows past its
  # in-memory threshold; the request below is tiny, so the case compresses
  # it by hand to reach the gate's Content-Encoding path. It goes to the
  # gate directly (not through nginx) to keep the raw request shape exact.
  def test_gate_accepts_gzip_encoded_upload_pack_request
    request_body = pkt_line("want #{head_sha}\n") + FLUSH_PKT + pkt_line("done\n")

    io = StringIO.new(+''.b)
    Zlib::GzipWriter.new(io).tap { |gz| gz.write(request_body) }.close

    response = Net::HTTP.new('127.0.0.1', GATE_PORT).request_post(
      "/#{repo.path_with_namespace}.git/git-upload-pack", io.string,
      'Content-Type' => 'application/x-git-upload-pack-request',
      'Content-Encoding' => 'gzip',
      'Authorization' => "Basic #{basic_auth_header}"
    )

    assert_equal '200', response.code, response.body
    assert_equal 'application/x-git-upload-pack-result', response['content-type']
    assert response.body.bytesize > 32, "expected a pack, got #{response.body.bytesize} bytes"
  end

  # A client that vanishes mid-request (Content-Length promises more than
  # it sends): the gate must cancel the gitaly call, not leak it or die.
  def test_aborted_upload_pack_request_leaves_the_gate_healthy
    body = pkt_line("want #{head_sha}\n") + FLUSH_PKT + pkt_line("done\n")

    socket = TCPSocket.new('127.0.0.1', GATE_PORT)
    socket.write(
      "POST /#{repo.path_with_namespace}.git/git-upload-pack HTTP/1.1\r\n" \
      "Host: 127.0.0.1:#{GATE_PORT}\r\n" \
      "Authorization: Basic #{basic_auth_header}\r\n" \
      "Content-Type: application/x-git-upload-pack-request\r\n" \
      "Content-Length: #{body.bytesize + 4096}\r\n" \
      "\r\n" + body
    )
    socket.close

    assert git_clone_result(repo, user: alice).success?
  end

  def test_ssh_fetch_supports_depth_then_unshallow
    Dir.mktmpdir('gitskiff-itest-ssh-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'itest-transport', '-f', private_key)
      assert status.success?, "ssh-keygen failed: #{err}"
      alice.keys.create!(title: 'itest transport ssh key', key: File.read("#{private_key}.pub").strip)

      work = ssh_clone(repo, private_key:)
      git!(work, 'fetch', '--quiet', '--depth=1', 'origin')
      assert_equal 'true', git!(work, 'rev-parse', '--is-shallow-repository').strip

      git!(work, 'fetch', '--quiet', '--unshallow', 'origin')
      assert_equal 'false', git!(work, 'rev-parse', '--is-shallow-repository').strip
    end
  end

  private

  FLUSH_PKT = '0000'

  def head_sha
    repo.repository.commit(repo.default_branch).id
  end

  def pkt_line(line)
    format('%04x', line.bytesize + 4) + line
  end

  def basic_auth_header
    Base64.strict_encode64("#{alice.username}:#{token_for(alice, 'repo:read')}")
  end
end
