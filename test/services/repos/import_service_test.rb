# frozen_string_literal: true

require 'test_helper'

# Repos::ImportService is the preflight URL check ("can this be imported?")
# run before a real import is attempted: no git fetch happens here, so these
# cases never touch Gitaly. The SSRF guard (Gitskiff::UrlBlocker) is
# exercised through it with a loopback URL, same guard the real import path
# (Repos::CreateService#validate_import / Repository::ImportJob) relies on.
class Repos::ImportServiceTest < ActiveSupport::TestCase
  def user
    @user ||= User.create!(
      username:              "test_import_svc_#{SecureRandom.hex(4)}",
      email:                 "test_import_svc_#{SecureRandom.hex(4)}@example.com",
      password:              'password123',
      password_confirmation: 'password123',
      name:                  'Import Service Test User'
    )
  end

  def teardown
    @user&.delete
  end

  def service(params) = Repos::ImportService.new(user, params)

  test 'rejects an unsupported URL scheme' do
    result = service(import_url: 'ftp://example.com/repo.git').try_repo_import

    assert result.error?
    assert_equal 403, result.http_status
    assert_match(/http\(s\)\/git protocol/i, result.message)
  end

  test 'rejects a git-protocol URL with no path' do
    result = service(import_url: 'git://example.com').try_repo_import

    assert result.error?
    assert_equal 403, result.http_status
    assert_match(/error address/i, result.message)
  end

  test 'a git-protocol URL with a path is accepted without any network check' do
    result = service(import_url: 'git://example.com/some/repo').try_repo_import

    assert result.success?
    assert_equal 'success', result.payload[:result]
  end

  test 'rejects an http(s) URL on a loopback address (SSRF guard)' do
    result = service(import_url: 'http://127.0.0.1/some/repo.git').try_repo_import

    assert result.error?
    assert_equal 400, result.http_status
    assert_match(/localhost|loopback/i, result.message)
  end

  test 'rejects an http(s) URL on the local network (SSRF guard)' do
    result = service(import_url: 'http://10.0.0.5/some/repo.git').try_repo_import

    assert result.error?
    assert_equal 400, result.http_status
    assert_match(/local network/i, result.message)
  end

  test 'a repository on this instance imports without a slow-import notice' do
    result = service(import_url: "git://#{Settings.gitskiff.host}/team/repo").try_repo_import

    assert result.success?
    assert_equal '', result.message
  end

  test 'other hosts get the slow-import notice naming the site' do
    {
      'git://github.com/owner/repo' => 'github.com',
      'git://www.gitlab.com/owner/repo' => 'gitlab.com',
      'git://git.example.com/owner/repo' => 'Third-party Git'
    }.each do |url, site|
      result = service(import_url: url).try_repo_import

      assert result.success?, url
      assert_includes result.message, "from #{site},", url
    end
  end

  test 'caches the preflight result under cache_key' do
    svc = service(import_url: 'ftp://example.com/repo.git')
    result = svc.try_repo_import_with_cache

    cached = Rails.cache.read(svc.cache_key)
    assert_equal result.status, cached.status
    assert_equal result.message, cached.message
    assert_equal result.http_status, cached.http_status
  end
end
