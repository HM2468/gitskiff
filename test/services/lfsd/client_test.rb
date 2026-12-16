# frozen_string_literal: true

require 'test_helper'

# Lfsd::Client against a stubbed transport (Gitskiff::HttpRequest): every
# request is signed with the internal token over the method, the path with
# its query and the exact body, and lfsd's admin answers are read by key.
class Lfsd::ClientTest < ActiveSupport::TestCase
  BASE_URL = 'http://lfsd.test:3356'
  OID = 'a' * 64

  def client(url: BASE_URL, token: 'secret') = Lfsd::Client.new(url:, token:)

  def ok(body) = response(200, body.to_json)

  def response(code, body = '', headers: {})
    Gitskiff::HttpRequest::Response.new(code:, body:, headers:)
  end

  # Runs the block with the transport replaced: every request records what
  # the client sent and answers the next canned response — a Response, or a
  # block raising the transport error.
  def with_transport(*answers)
    sent = []
    stub_singleton_method(Gitskiff::HttpRequest, :request) do |method, url, body: nil, headers: {}, timeout: 10, **|
      sent << { method: method.to_s.upcase, url:, body: body.to_s, headers: headers.dup, timeout: }
      answer = answers.shift or flunk "unexpected request #{method.to_s.upcase} #{url}"
      answer.respond_to?(:call) ? answer.call : answer
    end
    yield sent
  ensure
    restore_singleton_method(Gitskiff::HttpRequest, :request)
  end

  # The signature the client sent is the one lfsd computes for the same
  # method, path and body.
  def assert_signed(request, token: 'secret')
    path = request[:url].delete_prefix(BASE_URL)
    headers = request[:headers]
    expected = Gitskiff::Auth::InternalSigner.compute_signature(
      token, method: request[:method], path:, timestamp: headers['X-Internal-Timestamp'],
      nonce: headers['X-Internal-Nonce'], body: request[:body]
    )
    assert_equal expected, headers['X-Internal-Signature']
  end

  test 'repo_objects asks for one page of a repository, signed' do
    with_transport(ok('total' => 3, 'objects' => [ { 'oid' => OID, 'size' => 5, 'created_at' => '2026-12-16T00:00:00Z' } ])) do |sent|
      page = client.repo_objects(12, limit: 10, offset: 10)

      assert_equal 3, page['total']
      assert_equal OID, page['objects'].first['oid']
      assert_equal 'GET', sent.first[:method]
      assert_equal "#{BASE_URL}/admin/repos/12/objects?limit=10&offset=10", sent.first[:url]
      assert_equal Lfsd::Client::TIMEOUT, sent.first[:timeout]
      assert_signed sent.first
    end
  end

  test 'object returns the raw answer, a redirect included, and names the download' do
    redirect = response(302, headers: { 'Location' => 'https://bucket.example/signed' })
    with_transport(redirect) do |sent|
      answer = client.object(12, OID, filename: 'assets/data.bin')

      assert answer.redirect?
      assert_equal 'https://bucket.example/signed', answer.headers['Location']
      assert_equal "#{BASE_URL}/admin/repos/12/objects/#{OID}?filename=assets%2Fdata.bin", sent.first[:url]
      assert_equal Lfsd::Client::DOWNLOAD_TIMEOUT, sent.first[:timeout]
      assert_signed sent.first
    end
  end

  test 'unlink_repo deletes the links of a repository and returns how many went' do
    with_transport(ok('unlinked' => 3)) do |sent|
      assert_equal 3, client.unlink_repo(12)

      assert_equal [ 'DELETE', "#{BASE_URL}/admin/repos/12/links", '' ], sent.first.values_at(:method, :url, :body)
      assert_signed sent.first
    end
  end

  test 'repo_links reads the backfill state' do
    state = { 'legacy_column' => true, 'legacy_links' => 5,
              'unresolved' => [ { 'repo_name' => 'demo-team/lfs-demo-repo', 'links' => 5 } ], 'repos' => [] }
    with_transport(ok(state)) do |sent|
      assert_equal state, client.repo_links

      assert_equal 'GET', sent.first[:method]
      assert_equal "#{BASE_URL}/admin/repo-links", sent.first[:url]
      assert_signed sent.first
    end
  end

  test 'backfill posts the map as JSON, signed over the exact body' do
    with_transport(ok('moved' => 5, 'duplicates' => 0, 'recounted' => 2, 'unresolved' => [])) do |sent|
      result = client.backfill('demo-team/lfs-demo-repo' => 12)

      assert_equal 5, result['moved']
      request = sent.first
      assert_equal 'POST', request[:method]
      assert_equal "#{BASE_URL}/admin/repo-links/backfill", request[:url]
      assert_equal({ 'map' => { 'demo-team/lfs-demo-repo' => 12 } }, JSON.parse(request[:body]))
      assert_equal 'application/json', request[:headers]['Content-Type']
      assert_signed request
    end
  end

  test 'finalize raises LegacyLinksRemain with the count on 409' do
    with_transport(response(409, { 'remaining' => 3 }.to_json)) do |sent|
      error = assert_raises(Lfsd::LegacyLinksRemain) { client.finalize }

      assert_equal 3, error.remaining
      assert_equal 'POST', sent.first[:method]
      assert_signed sent.first
    end
  end

  test 'finalize returns the answer once the column is dropped' do
    with_transport(ok('dropped' => true)) do |sent|
      assert_equal({ 'dropped' => true }, client.finalize)

      assert_equal "#{BASE_URL}/admin/repo-links/finalize", sent.first[:url]
      assert_signed sent.first
    end
  end

  test 'a non-2xx answer, a non-JSON answer and a transport failure are all LfsServerUnavailable' do
    with_transport(response(500)) do
      error = assert_raises(Lfsd::LfsServerUnavailable) { client.repo_links }
      assert_equal 'HTTP 500', error.message
    end

    with_transport(response(200, '<html>')) do
      assert_raises(Lfsd::LfsServerUnavailable) { client.repo_links }
    end

    with_transport(-> { raise SocketError, 'getaddrinfo: Name or service not known' }) do
      error = assert_raises(Lfsd::LfsServerUnavailable) { client.repo_links }
      assert_equal 'getaddrinfo: Name or service not known', error.message
    end
  end

  test 'a trailing slash in the base url is dropped and the given token signs' do
    with_transport(ok({})) do |sent|
      client(url: "#{BASE_URL}/", token: 'other-token').repo_links

      assert_equal "#{BASE_URL}/admin/repo-links", sent.first[:url]
      assert_signed sent.first, token: 'other-token'
    end
  end

  test 'the LFS files service keeps rescuing the same error under its old name' do
    assert_equal Lfsd::LfsServerUnavailable, Repos::LfsObjectsService::LfsServerUnavailable
  end
end
