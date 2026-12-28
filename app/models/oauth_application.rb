# frozen_string_literal: true

# == Schema Information
#
# Table name: oauth_applications(OAuth applications)
#
#  id                     :integer          not null, primary key
#  access_limit           :integer          default(10000)
#  confidential           :boolean          default(TRUE), not null
#  description            :text             not null
#  dynamically_registered :boolean          default(FALSE), not null
#  logo                   :string
#  mcp                    :boolean          default(FALSE), not null
#  name                   :string           not null
#  oauth_type             :string           default("User")
#  provider_type          :string
#  redirect_uri           :text             not null
#  scopes                 :string           default(""), not null
#  secret                 :string           not null
#  site_url               :string           not null
#  uid                    :string           not null
#  created_at             :datetime
#  updated_at             :datetime
#  team_id                :integer          default(0)
#  user_id                :integer
#
# Indexes
#
#  idx_oauth_app_team_uid  (team_id,uid)
#  uq_oauth_app_mcp_user   (user_id) UNIQUE WHERE mcp
#  uq_oauth_app_uid        (uid) UNIQUE
#

class OauthApplication < Doorkeeper::Application
  LOGO_ALLOWED_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
  # Plain-http redirect URIs are only accepted for these (local agents / CLIs)
  LOOPBACK_HOSTS = %w[localhost 127.0.0.1 [::1]].freeze
  MAX_NAME_LENGTH = 64

  # access_tokens / authorized_tokens / access_grants come from Doorkeeper
  # (config access_token_class / access_grant_class)
  # Dynamically registered clients (RFC 7591, POST /oauth/register) have no owner
  belongs_to :user, class_name: 'User', optional: true
  belongs_to :team, optional: true

  validates :user, presence: true, unless: :dynamically_registered?
  validates :logo, presence: true, on: :create, unless: -> { dynamically_registered? || mcp? || user_id == 0 }
  # The logo is set by the direct-upload endpoint as a stored MinIO path
  # (/images/<bucket>/...); anything else (remote URLs, other prefixes) is rejected
  validates :logo, format: { with: %r{\A/images/}, message: :invalid_logo }, allow_blank: true
  # First-party (profile-managed) applications need a site and at least one
  # scope — a blank scope list would let the client request every configured
  # scope. Dynamically registered agents keep the looser RFC 7591 contract.
  validates :site_url, presence: true, unless: :dynamically_registered?
  validates :scopes, presence: true, unless: :dynamically_registered?
  validates :name, length: { maximum: MAX_NAME_LENGTH }
  validates :redirect_uri, oauth_redirect_uri: true

  scope :with_team_type, -> { where(oauth_type: 'Team') }
  scope :with_user_type, -> { where(oauth_type: 'User') }
  scope :dynamically_registered, -> { where(dynamically_registered: true) }
  scope :mcp, -> { where(mcp: true) }

  # The per-user OAuth application for AI agent (MCP) connections. Created
  # automatically with every account (User after_create), managed only on the
  # AI agents (MCP) settings page, never deletable and hidden from the
  # Applications settings page. Like the RFC 7591 agents it is a public
  # client (authorization code + PKCE, no secret), so there is no client
  # secret to manage; agents that cannot self-register get its client_id /
  # redirect URI from the MCP page.
  MCP_NAME         = 'MCP'
  MCP_REDIRECT_URI = 'gitskiff-mcp://oauth/callback'
  MCP_DESCRIPTION  = 'Dedicated OAuth application for AI agent (MCP) connections. ' \
                     'Managed on the AI agents (MCP) settings page; it cannot be deleted.'

  class << self
    # Revokes every token and grant of the application regardless of resource
    # owner (Doorkeeper's revoke_tokens_and_grants_for is per owner, and its
    # grant path raises on a nil owner). Used by secret rotation.
    def revoke_all_tokens_and_grants(application_id)
      now = Time.current.utc
      OauthAccessToken.where(application_id:, revoked_at: nil).update_all(revoked_at: now)
      OauthAccessGrant.where(application_id:, revoked_at: nil).update_all(revoked_at: now)
    end

    def create_mcp_application!(user)
      create!(
        user:, oauth_type: 'User', name: MCP_NAME,
        description: MCP_DESCRIPTION, site_url: Settings.gitskiff.url,
        redirect_uri: MCP_REDIRECT_URI,
        scopes: Doorkeeper.config.scopes.to_a.join(' '),
        confidential: false, mcp: true
      )
    end

    # Idempotent counterpart for seeds and backfills; new accounts go through
    # the User callback instead.
    def ensure_mcp_application!(user)
      user.oauth_applications.mcp.first || create_mcp_application!(user)
    end
  end

  # Logo

  def logo_url
    v = read_attribute(:logo).presence
    return v if v&.start_with?('/', 'http')
    nil
  end

  def upload_logo(file)
    return false unless file.respond_to?(:read)
    return false unless LOGO_ALLOWED_TYPES.include?(file.content_type)
    return false if file.size > 2.megabytes

    ext    = File.extname(file.original_filename).downcase.presence || '.jpg'
    bucket = Gitskiff.config.minio.buckets['images']
    # Unsaved records have no id yet (the profile create flow uploads before
    # save); a random key keeps MinIO paths unique in that window
    ident  = id || SecureRandom.hex(8)
    key    = "logos/oauth_application/#{ident}_#{Time.current.to_i}#{ext}"

    client = MinioClient.new
    client.ensure_bucket(bucket)
    return false unless client.upload(file.original_filename, bucket:, key:, body: file.read, content_type: file.content_type)

    persisted? ? update_column(:logo, "/images/#{bucket}/#{key}") : self.logo = "/images/#{bucket}/#{key}"
  end

  def remove_logo!
    update_column(:logo, nil)
  end

  # Type helpers

  def oauth_team?   = oauth_type == 'Team'
  def oauth_user?   = oauth_type == 'User'

  # Rate-limiting

  UNLIMITED = -1

  def access?
    access_limit == UNLIMITED || get_access_count <= access_limit
  end

  def redis_key
    "oauth_application_access_count:#{uid}"
  end

  def add_access_count
    ttl = (Date.current.end_of_day.to_i - Time.current.to_i).clamp(1, 86_400)
    redis.call('SET', redis_key, 0, 'EX', ttl, 'NX')
    redis.call('INCR', redis_key)
  end

  def get_access_count
    redis.call('GET', redis_key).to_i
  end

  def clear_access_count
    redis.call('DEL', redis_key)
  end

  private

  def redis
    Redis.current
  end
end
