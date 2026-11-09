# frozen_string_literal: true

require 'test_helper'

class Oauth::DynamicClientCleanupJobTest < ActiveSupport::TestCase
  include TicketCrudFixtures

  self.use_transactional_tests = true

  # A user-registered (non-dynamic) app also needs a site URL and scopes
  def client(created_at:, dynamic: true)
    OauthApplication.create!(name: 'Agent', description: '', redirect_uri: 'http://127.0.0.1/cb',
                             confidential: false, dynamically_registered: dynamic, created_at:,
                             site_url: (dynamic ? '' : 'https://example.com'), scopes: ('user:read' unless dynamic),
                             user: (fixture_user unless dynamic), logo: ('/images/test.png' unless dynamic))
  end

  def token(app, created_at:, last_used_at: nil, revoked_at: nil)
    OauthAccessToken.create!(application: app, resource_owner_id: fixture_user.id, expires_in: 3600,
                             created_at:, last_used_at:, revoked_at:)
  end

  test 'removes unused dynamic clients and keeps the rest' do
    fresh       = client(created_at: 1.hour.ago)
    never_used  = client(created_at: 2.days.ago)
    stale       = client(created_at: 90.days.ago).tap { |app| token(app, created_at: 60.days.ago) }
    revoked     = client(created_at: 90.days.ago).tap { |app| token(app, created_at: 1.day.ago, revoked_at: 1.hour.ago) }
    recent_use  = client(created_at: 90.days.ago).tap { |app| token(app, created_at: 60.days.ago, last_used_at: 1.day.ago) }
    owned       = client(created_at: 90.days.ago, dynamic: false)

    Oauth::DynamicClientCleanupJob.perform_now

    remaining = OauthApplication.where(id: [ fresh, never_used, stale, revoked, recent_use, owned ]).pluck(:id)
    assert_equal [ fresh.id, recent_use.id, owned.id ].sort, remaining.sort
    assert_not OauthAccessToken.exists?(application_id: stale.id)
  end
end
