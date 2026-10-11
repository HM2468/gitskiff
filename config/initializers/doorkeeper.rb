# frozen_string_literal: true

# OAuth 2.1 authorization server for third-party tools and AI agents:
# authorization code + PKCE (S256) only, short-lived access tokens with
# rotating refresh tokens, secrets stored hashed. Scopes share the PAT
# vocabulary (`resource:access`, see PersonalAccessToken::RESOURCES).
Doorkeeper.configure do
  orm :active_record

  access_token_class 'OauthAccessToken'
  access_grant_class 'OauthAccessGrant'
  application_class  'OauthApplication'

  # Authorization pages render inside the regular web app (session, locale)
  base_controller 'ApplicationController'

  # Back to the authorization request after sign-in (Devise stored location)
  resource_owner_authenticator do
    current_user || begin
      store_location_for(:user, request.fullpath) if request.get?
      redirect_to(new_user_session_path)
    end
  end

  # Security notice when the user approves an application on the consent page
  # (create); silent re-authorizations of an already granted app don't notify.
  # The token endpoint runs this hook too, so skip it there.
  after_successful_authorization do |controller, _context|
    next unless controller.is_a?(Doorkeeper::AuthorizationsController) && controller.action_name == 'create'

    user = controller.send(:current_user)
    application = controller.send(:pre_auth).client.application
    metadata = { 'user_id' => user.id, 'app_name' => application.name, 'locale' => I18n.locale.to_s }
    EventBus.publish('system.oauth_app_authorized', actor: nil, subject: nil, metadata:)
  end

  grant_flows %w[authorization_code]
  force_pkce
  pkce_code_challenge_methods %w[S256]

  authorization_code_expires_in 10.minutes
  access_token_expires_in 1.hour

  # Refresh tokens rotate: the previous one is revoked once the new access
  # token is used (needs oauth_access_tokens.previous_refresh_token)
  use_refresh_token

  access_token_generator 'OauthAccessToken'

  # Rows written before hashing was enabled still match as plain text
  hash_token_secrets fallback: :plain
  hash_application_secrets fallback: :plain

  # Must list every PersonalAccessToken::RESOURCES x ACCESS_LEVELS pair (app
  # constants cannot be autoloaded from an initializer; a model test checks it)
  default_scopes 'user:read'
  optional_scopes 'user:write',
                  'repo:read', 'repo:write',
                  'pull_request:read', 'pull_request:write',
                  'ticket:read', 'ticket:write',
                  'wiki:read', 'wiki:write',
                  'team:read', 'team:write',
                  'attachment:read', 'attachment:write'
  enforce_configured_scopes

  # HTTPS redirect URIs, except loopback ones used by local agents / CLIs
  force_ssl_in_redirect_uri { |uri| !OauthApplication::LOOPBACK_HOSTS.include?(uri.host) }

  # RFC 8707: the `resource` authorization parameter is stored on the grant
  # and copied onto its tokens (and their refreshed successors)
  custom_access_token_attributes [ :resource ]

  # Resource servers (the MCP service) validate tokens through the internal
  # HMAC API, not the public introspection endpoint
  allow_token_introspection false

  realm 'Gitskiff'
end

# RFC 8707: an authorization request for a resource Gitskiff does not serve
# fails with invalid_target (redirected back to the client like other errors)
Doorkeeper::Errors::InvalidTarget = Class.new(Doorkeeper::Errors::BaseResponseError)

Doorkeeper::OAuth::PreAuthorization.class_eval do
  validate :resource, error: Doorkeeper::Errors::InvalidTarget

  private

  def validate_resource
    OauthResources.known?(custom_access_token_attributes['resource'])
  end
end
