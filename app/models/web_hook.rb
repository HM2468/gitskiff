# frozen_string_literal: true

# == Schema Information
#
# Table name: web_hooks
#
#  id           :bigint(8)        not null, primary key
#  active       :boolean          default(TRUE), not null
#  auth_header  :string(128)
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
#  idx_web_hooks_creator     (creator_id)
#  idx_web_hooks_event_keys  (event_keys) USING gin
#  idx_web_hooks_hook_type   (hook_type)
#  idx_web_hooks_repo        (repo_id)
#  idx_web_hooks_team        (team_id)
#
# Foreign Keys
#
#  fk_rails_...  (creator_id => users.id)
#
class WebHook < ActiveRecord::Base
  belongs_to :repo,    optional: true
  belongs_to :team
  belongs_to :creator, class_name: 'User', foreign_key: :creator_id, optional: true

  # RFC 9110 field-name characters
  HEADER_NAME_FORMAT = /\A[A-Za-z0-9!#$%&'*+.^_`|~-]+\z/
  # Set by the dispatcher itself; an auth header must not override them
  RESERVED_HEADERS = %w[
    content-type content-length host connection transfer-encoding
    x-gitskiff-event x-gitskiff-delivery x-gitskiff-timestamp
  ].freeze

  enum :auth_type, { none: 'none', token: 'token', hmac: 'hmac' }, prefix: :auth
  enum :hook_type, { system: 'system', custom: 'custom' }

  encrypts :url
  encrypts :auth_secret

  normalizes :auth_header, with: ->(v) { v.strip }

  validates :url, presence: true, length: { maximum: 512 },
                  format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]) }
  validates :auth_secret, :auth_header, presence: true, if: :auth_enabled?
  validates :auth_header, length: { maximum: 128 }, format: { with: HEADER_NAME_FORMAT }, allow_blank: true
  validate  :auth_header_not_reserved
  validates :team_id, presence: true
  validate  :event_keys_within_allowed_scope, if: :custom?

  before_validation :clear_auth, if: :auth_none?

  has_many :deliveries, -> { where(channel: 'webhook', target_type: 'WebHook') },
           class_name:  'NotifyDelivery',
           foreign_key: :target_id,
           dependent:   :destroy

  scope :active,    -> { where(active: true) }
  scope :for_event, ->(key) { active.where('event_keys @> ARRAY[?]::text[]', key) }

  def repo_level? = repo_id.present?

  def auth_enabled? = auth_token? || auth_hmac?

  # token: the secret is sent verbatim as the header value (e.g. "Bearer xxx")
  # hmac:  the header carries "sha256=<hex HMAC-SHA256 of the body>"
  def sign_header(payload_body)
    case auth_type
    when 'token'
      { auth_header => auth_secret }
    when 'hmac'
      digest = OpenSSL::HMAC.hexdigest('SHA256', auth_secret, payload_body)
      { auth_header => "sha256=#{digest}" }
    else
      {}
    end
  end

  private

  def clear_auth
    self.auth_header = nil
    self.auth_secret = nil
  end

  def auth_header_not_reserved
    return if auth_header.blank? || RESERVED_HEADERS.exclude?(auth_header.downcase)

    errors.add(:auth_header, :exclusion)
  end

  def event_keys_within_allowed_scope
    allowed = EventBus::Registry.user_subscribable_keys
    blocked = event_keys - allowed
    errors.add(:event_keys, "contains non-subscribable events: #{blocked.join(', ')}") if blocked.any?
  end
end
