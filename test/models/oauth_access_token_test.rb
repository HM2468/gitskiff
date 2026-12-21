# frozen_string_literal: true

require 'test_helper'

class OauthAccessTokenTest < ActiveSupport::TestCase
  test 'doorkeeper scopes match the PAT scope vocabulary' do
    expected = PersonalAccessToken::RESOURCES.product(PersonalAccessToken::ACCESS_LEVELS.keys).map { |pair| pair.join(':') }

    assert_equal expected.sort, Doorkeeper.config.scopes.to_a.sort
  end

  test 'generates prefixed random tokens' do
    token = OauthAccessToken.generate

    assert token.start_with?(OauthAccessToken::TOKEN_PREFIX)
    assert_not_equal token, OauthAccessToken.generate
  end

  test 'write implies read and the highest requested level wins' do
    token = OauthAccessToken.new(scopes: 'repo:read repo:write ticket:read')

    assert_equal 'write', token.access_for('repo')
    assert token.allows?('repo', 'read')
    assert token.allows?('ticket', 'read')
    assert_not token.allows?('ticket', 'write')
    assert_not token.allows?('team', 'read')
  end
end
