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
#  uq_oauth_app_uid        (uid) UNIQUE
#

class OauthApplication < Doorkeeper::Application
  LOGO_ALLOWED_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
  # Plain-http redirect URIs are only accepted for these (local agents / CLIs)
  LOOPBACK_HOSTS = %w[localhost 127.0.0.1 [::1]].freeze

  # access_tokens / authorized_tokens / access_grants come from Doorkeeper
  # (config access_token_class / access_grant_class)
  # Dynamically registered clients (RFC 7591, POST /oauth/register) have no owner
  belongs_to :user, class_name: 'User', optional: true
  belongs_to :team, optional: true

  validates :user, presence: true, unless: :dynamically_registered?
  validates :logo, presence: true, on: :create, unless: -> { dynamically_registered? || user_id == 0 }

  scope :with_team_type, -> { where(oauth_type: 'Team') }
  scope :with_user_type, -> { where(oauth_type: 'User') }
  scope :dynamically_registered, -> { where(dynamically_registered: true) }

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
    key    = "logos/oauth_application/#{id}_#{Time.now.to_i}#{ext}"

    client = MinioClient.new
    client.ensure_bucket(bucket)
    return false unless client.upload(file.original_filename, bucket:, key:, body: file.read, content_type: file.content_type)

    update_column(:logo, "/images/#{bucket}/#{key}")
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
    ttl = (Date.today.end_of_day.to_i - Time.current.to_i).clamp(1, 86_400)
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
