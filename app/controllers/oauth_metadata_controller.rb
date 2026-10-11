# frozen_string_literal: true

# Public OAuth discovery documents that let AI agents connect with only the
# server URL: authorization server metadata (RFC 8414) and the API's
# protected resource metadata (RFC 9728). The MCP service publishes its own
# protected resource metadata.
class OauthMetadataController < ActionController::API
  before_action { response.set_header('Cache-Control', 'public, max-age=3600') }

  def authorization_server
    issuer = Settings.gitskiff.url
    render json: {
      issuer:,
      authorization_endpoint: "#{issuer}/oauth/authorize",
      token_endpoint: "#{issuer}/oauth/token",
      registration_endpoint: "#{issuer}/oauth/register",
      revocation_endpoint: "#{issuer}/oauth/revoke",
      scopes_supported: Doorkeeper.config.scopes.to_a,
      response_types_supported: %w[code],
      response_modes_supported: %w[query],
      grant_types_supported: %w[authorization_code refresh_token],
      code_challenge_methods_supported: Doorkeeper.config.pkce_code_challenge_methods_supported,
      token_endpoint_auth_methods_supported: %w[none client_secret_basic client_secret_post],
      revocation_endpoint_auth_methods_supported: %w[none client_secret_basic client_secret_post]
    }
  end

  def protected_resource
    render json: {
      resource: OauthResources.api,
      authorization_servers: [ Settings.gitskiff.url ],
      scopes_supported: Doorkeeper.config.scopes.to_a,
      bearer_methods_supported: %w[header],
      resource_name: 'Gitskiff API v2'
    }
  end
end
