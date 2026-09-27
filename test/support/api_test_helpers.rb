# frozen_string_literal: true

# Helpers for API v2 integration tests: scoped personal access tokens and
# JSON requests. Include in ActionDispatch::IntegrationTest subclasses.
module ApiTestHelpers
  # api_token(user, 'repo:read', 'ticket:write') => raw gsk_ token
  def api_token(user, *scopes)
    token = user.personal_access_tokens.create!(name: "test-#{SecureRandom.hex(4)}", scopes:, expiry: 'never')
    token.raw_token
  end

  def api_get(path, token:, params: {})
    get "/api/v2#{path}", params:, headers: token ? { 'Authorization' => "Bearer #{token}" } : {}
  end

  def json = response.parsed_body

  def assert_api_error(status, code)
    assert_response status
    assert_equal code, json.dig('error', 'code')
  end

  def assert_paginated
    assert json.is_a?(Array), 'expected a plain JSON array body'
    assert response.headers['X-Total-Count'].present?, 'missing X-Total-Count'
    assert response.headers['X-Total-Pages'].present?, 'missing X-Total-Pages'
  end
end
