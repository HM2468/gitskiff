# frozen_string_literal: true

require 'test_helper'

# Read-only wiki API. Runs against existing wiki data (a repo wiki with at
# least one page) since wiki content lives in Gitaly; skipped when none exists.
class Api::V2::WikiTest < ActionDispatch::IntegrationTest
  include ApiTestHelpers

  self.use_transactional_tests = true

  setup do
    @node = WikiNode.node_file.joins(:wiki_space).find { |n| n.wiki_space.repo.present? }
    skip 'no repo wiki page available' unless @node

    @repo  = @node.wiki_space.repo
    @user  = @repo.owner.is_a?(User) ? @repo.owner : @repo.creator
    skip 'no user able to read the wiki' unless @user && @node.wiki_space.can?(:read, @user)

    @token = api_token(@user, 'wiki:read')
    @base  = "/repos/#{@repo.path_with_namespace}/wiki"
  end

  test 'lists the page tree' do
    api_get "#{@base}/pages", token: @token

    assert_response :ok
    assert(json.any? { |n| n['id'] == @node.id && n['type'] == 'file' && n.key?('parent_id') })
  end

  test 'shows a page with its content' do
    api_get "#{@base}/pages/#{@node.id}", token: @token

    assert_response :ok
    assert_equal @node.git_path, json['path']
    assert json.key?('content')
  end

  test 'lists page history with pagination headers and reads a version' do
    api_get "#{@base}/pages/#{@node.id}/history", token: @token, params: { per_page: 1 }

    assert_response :ok
    assert_paginated
    skip 'page has no history' if json.empty?

    sha = json.first['id']
    api_get "#{@base}/pages/#{@node.id}/history/#{sha}", token: @token

    assert_response :ok
    assert_equal sha, json['sha']
    assert_equal @node.id, json.dig('page', 'id')
    assert_equal sha, json.dig('commit', 'id')
  end

  test 'returns 404 for an unknown version' do
    api_get "#{@base}/pages/#{@node.id}/history/0000000", token: @token

    assert_api_error :not_found, 'not_found'
  end

  test 'returns 404 for a missing page' do
    api_get "#{@base}/pages/0", token: @token

    assert_api_error :not_found, 'not_found'
  end

  test 'searches pages by name' do
    api_get "#{@base}/search", token: @token, params: { q: @node.name }

    assert_response :ok
    assert_paginated
    assert(json.any? { |n| n['id'] == @node.id })
  end

  test 'requires q for search' do
    api_get "#{@base}/search", token: @token

    assert_api_error :unprocessable_entity, 'validation_failed'
  end

  test 'requires the wiki:read scope' do
    api_get "#{@base}/pages", token: api_token(@user, 'repo:read')

    assert_api_error :forbidden, 'insufficient_scope'
  end

  test 'requires a token' do
    api_get "#{@base}/pages", token: nil

    assert_response :unauthorized
  end
end
