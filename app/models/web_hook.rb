# frozen_string_literal: true

class WebHook < ActiveRecord::Base
  belongs_to :repo, optional: true
  belongs_to :team

  enum :auth_type, { none: 'none', token: 'token', hmac: 'hmac' }, prefix: :auth

  encrypts :url
  encrypts :auth_secret

  validates :url, presence: true, length: { maximum: 512 },
                  format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]) }
  validates :auth_secret, presence: true, if: -> { auth_token? || auth_hmac? }
  validates :team_id, presence: true

  has_many :deliveries, -> { where(channel: 'webhook') },
           class_name:  'NotifyDelivery',
           foreign_key: :target_id,
           primary_key: :id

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
end
