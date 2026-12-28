# == Schema Information
#
# Table name: oauth_access_tokens(OAuth 2.0 access tokens)
#
#  id                     :integer          not null, primary key
#  available_access       :integer
#  content                :string           default(""), not null
#  description            :string
#  expires_in             :integer
#  last_used_at           :datetime
#  previous_refresh_token :string           default(""), not null
#  provider_account       :string
#  refresh_token          :string
#  resource               :string
#  revoked_at             :datetime
#  scopes                 :string
#  token                  :string           not null
#  created_at             :datetime         not null
#  updated_at             :datetime
#  application_id         :integer
#  resource_owner_id      :integer
#
# Indexes
#
#  idx_oauth_token_app                (application_id)
#  idx_oauth_token_app_owner_created  (application_id,resource_owner_id,created_at)
#  idx_oauth_token_owner_app          (resource_owner_id,application_id)
#  idx_oauth_token_provider_account   (provider_account)
#  uq_oauth_token_refresh_token       (refresh_token) UNIQUE
#  uq_oauth_token_token               (token) UNIQUE
#

# Doorkeeper access token (config access_token_class). token / refresh_token
# are stored as SHA-256 digests (hash_token_secrets); scopes use the PAT
# vocabulary, see ScopedToken.
class OauthAccessToken < Doorkeeper::AccessToken
  TOKEN_PREFIX = 'gso_'

  include ScopedToken

  # :application comes from Doorkeeper (config application_class)
  belongs_to :user, class_name: 'User', foreign_key: 'resource_owner_id', optional: true

  validate :resource_owner_is_valid, on: :create

  # Unrevoked tokens that are not expired yet (expires_in nil = never)
  scope :active, -> {
    where(revoked_at: nil)
      .where("expires_in IS NULL OR created_at + expires_in * interval '1 second' > ?", Time.current)
  }
  # Grants the application still holds: unrevoked tokens usable directly or
  # through their refresh token
  scope :authorized, -> {
    where(revoked_at: nil)
      .where("refresh_token IS NOT NULL OR expires_in IS NULL OR created_at + expires_in * interval '1 second' > ?", Time.current)
  }

  # Doorkeeper access_token_generator: the prefix lets secret scanners and the
  # API tell OAuth tokens apart from PATs (gsk_)
  def self.generate(_attributes = {})
    "#{TOKEN_PREFIX}#{SecureRandom.hex(20)}"
  end

  # Active token for a raw bearer value, or nil
  def self.authenticate(raw)
    raw = raw.to_s
    return if raw.blank? || raw.size > PersonalAccessToken::MAX_TOKEN_LENGTH

    token = by_token(raw)
    token if token&.accessible?
  end

  def granted_scopes = scopes.to_a

  # Issued for the API / git over HTTP rather than the MCP service (RFC 8707)
  def for_api? = OauthResources.api?(resource)

  # Issued for the MCP service. The API never accepts it; the MCP service
  # exchanges it for a short-lived API token (Api::V1::Internal::OauthController)
  def for_mcp? = resource.present? && resource == OauthResources.mcp

  private

  def resource_owner_is_valid
    errors.add(:resource_owner_id) if user.try(:removed?)
  end
end
