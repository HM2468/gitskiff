# == Schema Information
#
# Table name: oauth_access_tokens(OAuth 2.0 access tokens)
#
#  id                :integer          not null, primary key
#  available_access  :integer
#  content           :string           default(""), not null
#  description       :string
#  expires_in        :integer
#  provider_account  :string
#  refresh_token     :string
#  revoked_at        :datetime
#  scopes            :string
#  token             :string           not null
#  created_at        :datetime         not null
#  updated_at        :datetime
#  application_id    :integer
#  resource_owner_id :integer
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
    metadata = { 'user_id' => user.id, 'token_desc' => description, 'locale' => I18n.locale.to_s }
    if transaction_include_any_action?([ :create ])
      EventBus.publish('system.access_token_created',    actor: nil, subject: nil, metadata:)
    elsif transaction_include_any_action?([ :update ])
      EventBus.publish('system.access_token_regenerated',    actor: nil, subject: nil, metadata:) if previous_changes.has_key?(:token)
      EventBus.publish('system.access_token_scopes_changed', actor: nil, subject: nil, metadata:) if previous_changes.has_key?(:scopes)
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
