# frozen_string_literal: true

# == Schema Information
#
# Table name: web_hooks
#
#  id           :bigint(8)        not null, primary key
#  active       :boolean          default(TRUE), not null
#  auth_secret  :text
#  auth_type    :string(32)       default("none"), not null
#  description  :text
#  event_filter :jsonb            not null
#  event_keys   :text             default([]), not null, is an Array
#  hook_type    :string(16)       default("system"), not null
#  url          :text             not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  creator_id   :integer
#  repo_id      :integer
#  team_id      :integer          not null
#
# Indexes
#
#  index_web_hooks_on_creator_id  (creator_id)
#  index_web_hooks_on_event_keys  (event_keys) USING gin
#  index_web_hooks_on_hook_type   (hook_type)
#  index_web_hooks_on_repo_id     (repo_id)
#  index_web_hooks_on_team_id     (team_id)
#
# Foreign Keys
#
#  fk_rails_...  (creator_id => users.id)
#
class WebHook < ActiveRecord::Base
  belongs_to :repo,    optional: true
  belongs_to :team
  belongs_to :creator, class_name: 'User', foreign_key: :creator_id, optional: true

  enum :auth_type, { none: 'none', token: 'token', hmac: 'hmac' }, prefix: :auth
  enum :hook_type, { system: 'system', custom: 'custom' }

  encrypts :url
  encrypts :auth_secret

  validates :url, presence: true, length: { maximum: 512 },
                  format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]) }
  validates :auth_secret, presence: true, if: -> { auth_token? || auth_hmac? }
  validates :team_id, presence: true
  validate  :event_keys_within_allowed_scope, if: :custom?

  has_many :deliveries, -> { where(channel: 'webhook', target_type: 'WebHook') },
           class_name:  'NotifyDelivery',
           foreign_key: :target_id,
           dependent:   :destroy

  scope :active,    -> { where(active: true) }
  scope :for_event, ->(key) { active.where('event_keys @> ARRAY[?]::text[]', key) }

  def repo_level? = repo_id.present?

  def sign_header(payload_body)
    case auth_type
    when 'token'
      { 'X-Gitskiff-Token' => auth_secret }
    when 'hmac'
      digest = OpenSSL::HMAC.hexdigest('SHA256', auth_secret, payload_body)
      { 'X-Gitskiff-Signature' => "sha256=#{digest}" }
    else
      {}
    end
  end

  private

  def event_keys_within_allowed_scope
    allowed = EventBus::Registry.user_subscribable_keys
    blocked = event_keys - allowed
    errors.add(:event_keys, "contains non-subscribable events: #{blocked.join(', ')}") if blocked.any?
  end
end
