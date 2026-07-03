# frozen_string_literal: true

# == Schema Information
#
# Table name: oauth_applications(OAuth applications)
#
#  id            :integer          not null, primary key
#  access_limit  :integer          default(10000)
#  description   :text             not null
#  logo          :string(191)
#  name          :string(191)      not null
#  oauth_type    :string(191)      default("User")
#  provider_type :string(191)
#  redirect_uri  :text             not null
#  scopes        :string(191)      default(""), not null
#  secret        :string(191)      not null
#  site_url      :string(191)      not null
#  uid           :string(191)      not null
#  created_at    :datetime
#  updated_at    :datetime
#  team_id       :integer          default(0)
#  user_id       :integer          not null
#
# Indexes
#
#  index_oauth_applications_on_team_id_and_uid  (team_id,uid)
#  index_oauth_applications_on_uid              (uid) UNIQUE
#

class OauthApplication < Doorkeeper::Application
  LOGO_ALLOWED_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze

  USER_SCOPE = %w[user_info repos pull_requests tickets notes keys hook groups gists teams emails].freeze
  TEAM_SCOPE = %w[user_info team_info user_detail tickets repos members groups pull_requests notes statistics attach_files wiki_entries].freeze

  # UIDs of pre-installed system OAuth applications whose client_secret is
  # configured via environment variables (OAUTH_APP_<UID>_SECRET).
  # Add entries here when bootstrapping new built-in applications.
  BUILTIN_APP_UIDS = (ENV['OAUTH_BUILTIN_APP_UIDS'] || '').split(',').map(&:freeze).freeze

  belongs_to :user, class_name: 'User'
  belongs_to :team, optional: true

  has_many :authorized_tokens,
           -> { where(revoked_at: nil) },
           class_name:  'OauthAccessToken',
           foreign_key: :application_id,
           dependent:   :destroy
  has_many :oauth_refs,      dependent: :destroy
  has_many :access_grants,   dependent: :destroy, class_name: 'OauthAccessGrant', foreign_key: :application_id
  has_many :content_reviews, as: :reviewable

  validates :logo, presence: true, on: :create, if: -> { user_id != 0 }

  scope :with_team_type, -> { where(oauth_type: 'Team') }
  scope :with_user_type, -> { where(oauth_type: 'User') }
  scope :effective_applications, ->(user) {
    joins(:authorized_tokens)
      .where(oauth_access_tokens: { resource_owner_id: user.try(:id), provider_account: nil, revoked_at: nil })
      .where('oauth_access_tokens.expires_in IS NULL OR oauth_access_tokens.created_at + (oauth_access_tokens.expires_in * interval \'1 second\') > ?', Time.current)
      .group('oauth_applications.id')
  }

  # ── Logo ─────────────────────────────────────────────────────────────────────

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

  # ── Type helpers ─────────────────────────────────────────────────────────────

  def oauth_team?   = oauth_type == 'Team'
  def oauth_user?   = oauth_type == 'User'
  def oauth_system? = id == Settings.gitskiff.system_oauth_application_id

  def get_oauth_teams(user)
    if team_id.to_i > 0
      user.teams.where(id: team_id)
    else
      user.teams.where(id: oauth_refs.where(target_type: 'Team').pluck(:target_id))
    end
  end

  # ── Built-in application secret resolution ───────────────────────────────────

  # Returns the client_secret for built-in applications whose credentials
  # are stored in environment variables rather than the database.
  # ENV key format: OAUTH_APP_<UID_UPCASED_SLUG>_SECRET
  def self.builtin_secret_for(uid)
    slug = uid.gsub(/[^a-zA-Z0-9]/, '_').upcase
    ENV["OAUTH_APP_#{slug}_SECRET"]
  end

  # ── Rate-limiting ─────────────────────────────────────────────────────────────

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

  # ── OpenID / third-party provider ────────────────────────────────────────────

  def is_openid_application?
    provider_type == 'third_party'
  end

  def set_openid_application(boolean)
    if boolean
      update(provider_type: 'third_party')
    else
      update(provider_type: nil)
      authorized_tokens.where.not(provider_account: nil).update_all(revoked_at: Time.current)
    end
  end

  private

  def redis
    Redis.current
  end
end
