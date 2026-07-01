# == Schema Information
#
# Table name: oauth_access_tokens(OAuth 2.0 access tokens)
#
#  id                :integer          not null, primary key
#  available_access  :integer
#  content           :string(191)      default(""), not null
#  description       :string(191)
#  expires_in        :integer
#  provider_account  :string(191)
#  refresh_token     :string(191)
#  revoked_at        :datetime
#  scopes            :string(191)
#  token             :string(191)      not null
#  created_at        :datetime         not null
#  updated_at        :datetime
#  application_id    :integer
#  resource_owner_id :integer
#
# Indexes
#
#  index_oauth_access_tokens_on_appid_ownerid_createdat  (application_id,resource_owner_id,created_at)
#  index_oauth_access_tokens_on_application_id           (application_id)
#  index_oauth_access_tokens_on_provider_account         (provider_account)
#  index_oauth_access_tokens_on_refresh_token            (refresh_token) UNIQUE
#  index_oauth_access_tokens_on_token                    (token) UNIQUE
#  index_oauth_access_tokens_on_user_app                 (resource_owner_id,application_id)
#

class OauthAccessToken < Doorkeeper::AccessToken
  belongs_to :user, class_name: 'User', foreign_key: 'resource_owner_id'
  belongs_to :application, class_name: 'OauthApplication', inverse_of: :access_tokens

  validates :description, presence: true, length: { maximum: 50 }, if: :system_application?
  validates :description, uniqueness: { scope: :resource_owner_id }, if: :system_application?
  validate  :resource_owner_is_valid, on: :create

  scope :effective_interval, -> { where("(created_at + Interval expires_in second) > '#{Time.now}' OR expires_in IS NULL") }
  scope :effective_tokens, ->(app_id, user_id) { authorized_tokens_for(app_id, user_id).effective_interval }

  def self.find_active_by_token(token)
    token = find_by(token:)
    token&.revoked_at.blank? ? token : nil
  end

  def self.generate(params = {})
    string = "gtk#{Time.now}"
    params.each do |k, v|
      string += "#{k}#{v}"
    end
    Digest::MD5.hexdigest string
  end

  def self.authorized_tokens_for(application_id, resource_owner_id)
    order('created_at DESC').
    where(application_id:,
          resource_owner_id:,
          revoked_at: nil)
  end

  def include_repos?
    filter_scopes?('repos')
  end

  def include_pull_code?
    filter_scopes?('pull_code')
  end

  def filter_scopes?(scope)
    scopes.to_a.each do |sco|
      return true if sco == scope
    end
    false
  end

  def all_scopes?
    (application.scopes.to_a - scopes.to_a).blank?
  end

  def available_access?
    if available_access.present?
      return available_access > 0
    end
    false
  end

  def revoke_pull_code_token
    self.decrement!(:available_access) if available_access?
  end

  after_commit :on_access_token_commit

  private

  def on_access_token_commit
    return unless personal_access_token?
    metadata = { "user_id" => user.id, "token_desc" => description, "locale" => I18n.locale.to_s }
    if transaction_include_any_action?([ :create ])
      EventBus.publish("system.access_token_created",    actor: nil, subject: nil, metadata:)
    elsif transaction_include_any_action?([ :update ])
      EventBus.publish("system.access_token_regenerated",    actor: nil, subject: nil, metadata:) if previous_changes.has_key?(:token)
      EventBus.publish("system.access_token_scopes_changed", actor: nil, subject: nil, metadata:) if previous_changes.has_key?(:scopes)
    end
  end

  def personal_access_token?
    application.present? && application.id == Settings.gitskiff.system_oauth_application_id
  end

  def system_application?
    application.try(:is_system_oauth_application?)
  end

  def resource_owner_is_valid
    errors.add(:resource_owner_id) if user.try(:removed?)
  end
end
