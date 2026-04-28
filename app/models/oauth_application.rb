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

  validates :logo, presence: true, on: :create, if: -> { user_id != 0 }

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

  belongs_to :user, class_name: 'User'
  has_many :authorized_tokens, -> { where('"oauth_access_tokens"."revoked_at" IS NULL') }, class_name: 'OauthAccessToken', dependent: :destroy, foreign_key: 'application_id'
  has_many :oauth_refs, dependent: :destroy
  has_many :access_grants, dependent: :destroy, class_name: 'OauthAccessGrant', foreign_key: 'application_id'
  has_many :content_reviews, as: :reviewable
  belongs_to :team

  scope :with_team_type, -> { where("\"oauth_applications\".oauth_type = 'Team'") }
  scope :with_user_type, -> { where("\"oauth_applications\".oauth_type = 'User'") }
  scope :effective_applications, ->(user) {
    joins('INNER JOIN oauth_access_tokens on oauth_access_tokens.application_id = oauth_applications.id')
    .where("oauth_access_tokens.resource_owner_id = #{user.try(:id)}")
    .where('oauth_access_tokens.provider_account IS NULL')
    .where('oauth_access_tokens.revoked_at IS NULL')
    .where("(oauth_access_tokens.created_at + Interval oauth_access_tokens.expires_in second) > '#{Time.now}' OR oauth_access_tokens.expires_in IS NULL")
    .group('oauth_applications.id')
  }

  USER_SCOPE = %w[user_info repos pull_requests tickets notes keys hook groups gists teams emails]
  TEAM_SCOPE = %w[user_info team_info user_detail tickets repos projects members groups pull_requests notes statistics attach_files doc_nodes]

  GITSKIFF_PLUS = 'gitskiff-plus'

  ACCESS_LIMIT_MAP = {
    'team' => 100000
  }

  APP_RELANUCH_CONFIGS = {
    'a686aebf2e0938ac11788f2e056986240e4f48e14abdb36c68833c0aa235f5cf' => {
      'client_secret' => '67b5309f446f5813f9d79f466b83e47eda27fa5db404e1e2c8b2330adbb07340'
    }
  }

  def self.find_by(*args)
    super(*args)
  end

  def access?
    self.access_limit == -1 || get_access_count <= self.access_limit
  end

  def oauth_team?
    oauth_type == 'Team'
  end

  # Override By Premium
  def oauth_user?
    oauth_type == 'User'
  end

  def oauth_system?
    id == Settings.gitskiff.system_oauth_application_id
  end

  def get_oauth_teams(user)
    if team_id > 0
      user.teams.where(id: team_id)
    else
      team_ids = oauth_refs.where("target_type = 'Team'").pluck(:target_id)
      user.teams.where(id: team_ids)
    end
  end

  def redis_key
    "oauth_application_access_count:#{self.uid}"
  end

  def add_access_count
    if !!Rails.cache.fetch(redis_key)
      Rails.cache.incr redis_key
    else
      ex_at = (Date.today.to_time + 1.day).to_i - Time.now.to_i
      Rails.cache.setex redis_key, ex_at, 1
    end
  end

  def get_access_count
    Rails.cache.get(redis_key).to_i
  end

  def clear_access_count
    Rails.cache.delete_multi(Array(redis_key))
  end

  def is_openid_application?
    provider_type == 'third_party'
  end

  def set_openid_application(boolean)
    if boolean
      update(provider_type: 'third_party')
    else
      update(provider_type: nil)
      authorized_tokens.where('provider_account is not null').update_all(revoked_at: Time.now)
    end
  end
end
