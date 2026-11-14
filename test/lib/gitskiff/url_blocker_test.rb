# frozen_string_literal: true

require 'test_helper'

class Gitskiff::UrlBlockerTest < ActiveSupport::TestCase
  test 'blocks loopback, private, and link-local destinations' do
    [
      'http://127.0.0.1:8080/hook',
      'http://[::1]/hook',
      'http://10.0.0.8/hook',
      'http://169.254.169.254/latest/meta-data'
    ].each do |url|
      assert Gitskiff::UrlBlocker.blocked_url?(url, schemes: %w[http https],
                                                     allow_localhost: false, allow_local_network: false), url
    end
  end

  test 'allows public IP destinations and permitted local fetches' do
    refute Gitskiff::UrlBlocker.blocked_url?('https://8.8.8.8/hook', schemes: %w[http https],
                                                                         allow_localhost: false, allow_local_network: false)
    refute Gitskiff::UrlBlocker.blocked_url?('http://127.0.0.1:8080/hook', schemes: %w[http https],
                                                                            allow_localhost: true, allow_local_network: true)
  end

  test 'rejects unsupported schemes and newline-obfuscated URLs' do
    assert Gitskiff::UrlBlocker.blocked_url?('file:///etc/passwd', schemes: %w[http https])
    assert Gitskiff::UrlBlocker.blocked_url?('http://example.com/%0a@127.0.0.1', schemes: %w[http https])
  end

  test 'DNS resolution failure is blocked' do
    with_dns_response(->(*) { raise SocketError, 'unavailable' }) do
      assert Gitskiff::UrlBlocker.blocked_url?('https://example.com/repo.git', allow_internal: false)
    end
  end

  test 'resolved address comes from the validated DNS response without resolving twice' do
    calls = 0
    with_dns_response(->(*) { calls += 1; [Addrinfo.ip('8.8.8.8')] }) do
      assert_equal '8.8.8.8', Gitskiff::UrlBlocker.resolved_address!('https://example.com/repo.git')
      assert_equal 1, calls
    end
  end

  test 'mixed public and private DNS responses are rejected before pinning' do
    with_dns_response([Addrinfo.ip('8.8.8.8'), Addrinfo.ip('127.0.0.1')]) do
      assert_raises(Gitskiff::UrlBlocker::BlockedUrlError) do
        Gitskiff::UrlBlocker.resolved_address!('https://example.com/repo.git')
      end
    end
  end

  test 'scp style SSH addresses are validated before pinning' do
    with_dns_response([Addrinfo.ip('8.8.8.8')]) do
      assert_equal '8.8.8.8', Gitskiff::UrlBlocker.resolved_address!('git@example.com:team/repo.git')
    end
  end
  private

  def with_dns_response(response)
    original = Addrinfo.method(:getaddrinfo)
    Addrinfo.define_singleton_method(:getaddrinfo) do |*args|
      response.respond_to?(:call) ? response.call(*args) : response
    end
    yield
  ensure
    Addrinfo.define_singleton_method(:getaddrinfo, original)
  end
end
