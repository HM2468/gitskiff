# frozen_string_literal: true

# OAuth resource servers Gitskiff issues tokens for (RFC 8707 resource
# indicators). A token is bound to the `resource` of its authorization
# request; requests without one target the API, which also covers git over
# HTTP. MCP tokens are only accepted by the MCP service, which exchanges them
# for short-lived API tokens to call the API on the user's behalf.
module OauthResources
  module_function

  def api = "#{Settings.gitskiff.url}/api/v2"
  def mcp = Settings.gitskiff.oauth.mcp_url

  # RFC 9728 metadata of the API, advertised in WWW-Authenticate on 401
  def api_metadata_url = "#{Settings.gitskiff.url}/.well-known/oauth-protected-resource/api/v2"

  def known?(resource)
    resource.blank? || (resource.is_a?(String) && [ api, mcp ].include?(resource))
  end

  def api?(resource) = resource.blank? || resource == api
end
