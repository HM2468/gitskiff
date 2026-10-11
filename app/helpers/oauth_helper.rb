# frozen_string_literal: true

# OAuth authorization page and the authorized applications settings page.
module OauthHelper
  # [[resource, access], ...] in PersonalAccessToken::RESOURCES order, keeping
  # the highest level when both read and write of a resource are present
  def oauth_scope_levels(scopes)
    probe = OauthAccessToken.new(scopes: Array(scopes).join(' '))
    PersonalAccessToken::RESOURCES.filter_map do |resource|
      access = probe.access_for(resource)
      [ resource, access ] if access
    end
  end

  # Host the user is sent back to after the decision, e.g. "localhost:33418"
  def oauth_redirect_host(redirect_uri)
    uri = URI.parse(redirect_uri.to_s)
    return redirect_uri.to_s if uri.host.blank?

    uri.port == uri.default_port ? uri.host : "#{uri.host}:#{uri.port}"
  rescue URI::InvalidURIError
    redirect_uri.to_s
  end
end
