# frozen_string_literal: true

# OAuth endpoints for the MCP service (golang/mcp), a resource server outside
# the monolith.
#
# introspect follows RFC 7662: any token that is unknown, expired, revoked,
# belongs to an inactive user or a non-user application is reported as
# { active: false } with 200, never an error.
#
# exchange follows RFC 8693: the MCP service trades the user's MCP-audience
# token for a short-lived API v2 token with the same user, application and
# scopes, and calls /api/v2 with it like any OAuth client. API v2 itself never
# accepts MCP-audience tokens, so a leaked MCP token is useless without the
# internal secret that signs this request.
class Api::V1::Internal::OauthController < Api::V1::Internal::BaseController
  # Lifetime of an exchanged token, capped by the subject token's own expiry
  EXCHANGED_TOKEN_TTL = 5.minutes
  ACCESS_TOKEN_TYPE = 'urn:ietf:params:oauth:token-type:access_token'

  # POST /api/v1/internal/oauth/introspect
  # token    — the raw bearer value
  # resource — optional; when given the token must have been issued for it
  def introspect
    return unless required_params!(:token)

    token = OauthAccessToken.authenticate(params[:token])
    return render json: { active: false } unless introspectable?(token)

    token.touch_last_used!
    render json: introspection(token)
  end

  # POST /api/v1/internal/oauth/exchange
  # subject_token — the raw MCP-audience bearer value
  def exchange
    return unless required_params!(:subject_token)

    subject = OauthAccessToken.authenticate(params[:subject_token])
    return render json: { error: 'invalid_grant' }, status: :bad_request unless exchangeable?(subject)

    subject.touch_last_used!
    token = OauthAccessToken.create!(application: subject.application, resource_owner_id: subject.resource_owner_id,
                                     scopes: subject.scopes.to_s, resource: OauthResources.api,
                                     expires_in: exchanged_lifetime(subject))
    render json: {
      access_token: token.plaintext_token,
      issued_token_type: ACCESS_TOKEN_TYPE,
      token_type: 'Bearer',
      expires_in: token.expires_in,
      scope: token.granted_scopes.join(' ')
    }
  end

  private

  def usable?(token) = token&.application&.oauth_user? && token.user&.active?

  def introspectable?(token)
    return false unless usable?(token)

    params[:resource].blank? || audience(token) == params[:resource]
  end

  def exchangeable?(token) = usable?(token) && token.for_mcp? && exchanged_lifetime(token).positive?

  def exchanged_lifetime(token)
    return EXCHANGED_TOKEN_TTL.to_i if token.expires_in.nil?

    [ EXCHANGED_TOKEN_TTL.to_i, (token.created_at + token.expires_in - Time.current).floor ].min
  end

  def audience(token) = token.resource.presence || OauthResources.api

  def introspection(token)
    {
      active: true,
      token_type: 'Bearer',
      sub: token.user.id.to_s,
      user_id: token.user.id,
      username: token.user.username,
      scope: token.granted_scopes.join(' '),
      client_id: token.application.uid,
      aud: audience(token),
      iat: token.created_at.to_i,
      exp: token.expires_in && (token.created_at + token.expires_in).to_i
    }
  end
end
