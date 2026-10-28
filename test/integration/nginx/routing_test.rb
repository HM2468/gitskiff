# frozen_string_literal: true

require_relative '../../test_helper'
require 'net/http'

# The production gateway rules (docker/nginx: nginx.conf, conf.d, stream.d,
# proxy_params) in front of the integration stack, through the integration
# nginx of Procfile.test: each location reaches the backend it is meant for.
# The git, LFS and SSH cases enter through the same nginx; these pin the
# routing itself, which a wrong location would break without any of them
# noticing the cause.
class NginxRoutingIntegrationTest < IntegrationTests::TestCase
  LFS_MEDIA_TYPE = 'application/vnd.git-lfs+json'

  setup { IntegrationTests::GitClient.ensure_stack! }

  def routing_user = @routing_user ||= IntegrationTests::Fixtures.create_user('itest-nginx-routing')

  def routing_repo
    @routing_repo ||= IntegrationTests::Fixtures.create_repo(routing_user, path: 'itest-nginx-routing-repo',
                                                                           user: routing_user)
  end

  def nginx_request(request_class, path, username: nil, password: nil, body: nil, headers: {})
    uri = URI("http://127.0.0.1:#{NGINX_PORT}#{path}")
    request = request_class.new(uri, headers)
    request.basic_auth(username, password) if username
    request.body = body if body
    Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
  end

  # "/" goes to Rails, with the request id nginx generates ($request_id, 32
  # hex digits) forwarded by proxy_params and echoed back by Rails
  def test_web_pages_reach_rails_with_the_forwarded_request_id
    response = nginx_request(Net::HTTP::Get, '/login')

    assert_equal '200', response.code
    assert_includes response.body, 'id="new_user"'
    assert_match(/\A\h{32}\z/, response['X-Request-Id'])
  end

  def test_git_smart_http_reaches_the_gate
    response = nginx_request(Net::HTTP::Get, "/#{routing_repo.path_with_namespace}.git/info/refs?service=git-upload-pack",
                             username: routing_user.username, password: token_for(routing_user, 'repo:read'))

    assert_equal '200', response.code
    assert_equal 'application/x-git-upload-pack-advertisement', response['Content-Type']
  end

  # The gate answers unauthenticated LFS requests with an LFS error body and
  # LFS-Authenticate; Rails knows neither
  def test_lfs_api_reaches_the_gate
    body = { operation: 'download', transfers: [ 'basic' ], objects: [ { oid: 'a' * 64, size: 1 } ] }.to_json
    response = nginx_request(Net::HTTP::Post, "/#{routing_repo.path_with_namespace}.git/info/lfs/objects/batch",
                             body:, headers: { 'Content-Type' => LFS_MEDIA_TYPE, 'Accept' => LFS_MEDIA_TYPE })

    assert_equal '401', response.code
    assert_equal LFS_MEDIA_TYPE, response['Content-Type']
    assert response['LFS-Authenticate'].present?
  end

  # No precompiled assets volume in front of the test stack: /assets/ falls
  # through to Rails (try_files ... @rails), which serves the asset
  def test_assets_without_a_local_file_fall_back_to_rails
    response = nginx_request(Net::HTTP::Get, ActionController::Base.helpers.asset_path('application.js'))

    assert_equal '200', response.code
    assert_includes response['Content-Type'], 'javascript'
  end

  # The test stack has no MCP server: nginx's own 502 shows /mcp is routed
  # to the mcp upstream instead of falling through to Rails
  def test_mcp_is_routed_to_the_mcp_upstream
    response = nginx_request(Net::HTTP::Get, '/mcp')

    assert_equal '502', response.code
    assert_includes response.body, '<center>nginx'
  end
end
