# frozen_string_literal: true

# == Schema Information
#
# Table name: web_hooks
#
#  id           :bigint(8)        not null, primary key
#  active       :boolean          default(TRUE), not null
#  auth_config    :jsonb            not null
#  auth_header  :string(128)
#  auth_secret  :text
#  auth_type    :string(32)       default("none"), not null
#  description  :text
#  title        :string(128)
#  event_filter :jsonb            not null
#  event_keys   :text             default([]), not null, is an Array
#  hook_type    :string(16)       default("system"), not null
#  url          :text             not null
#  custom_headers :text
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
  # Set by the dispatcher itself; configured headers must not override them
  RESERVED_HEADERS = %w[
    content-type content-length host connection transfer-encoding
    x-gitskiff-event x-gitskiff-delivery x-gitskiff-timestamp x-gitskiff-webhook-version
  ].freeze
  MAX_CUSTOM_HEADERS = 10
  # Deliveries that failed all retries in a row before the hook is switched off
  AUTO_DISABLE_THRESHOLD = 10

  HMAC_ALGORITHMS = %w[sha1 sha256 sha512].freeze
  HMAC_ENCODINGS  = %w[hex base64].freeze
  # GitHub-compatible defaults
  HMAC_DEFAULTS = {
    'algorithm'      => 'sha256',
    'encoding'       => 'hex',
    'sign_template'  => '{body}',
    'value_template' => 'sha256={signature}'
  }.freeze
  # Placeholders available in templates and custom header values; {body} only in
  # sign_template, {signature} only in value_template
  CONTEXT_PLACEHOLDERS = %w[timestamp delivery_id event].freeze

  enum :auth_type, { none: 'none', token: 'token', hmac: 'hmac' }, prefix: :auth
  enum :hook_type, { system: 'system', custom: 'custom' }

  serialize :custom_headers, coder: JSON, type: Array
  encrypts :url
  encrypts :auth_secret
  encrypts :custom_headers

  normalizes :auth_header, with: ->(v) { v.strip }
  normalizes :custom_headers, with: ->(rows) {
    Array(rows).filter_map do |row|
      row = row.to_h.stringify_keys
      name = row['name'].to_s.strip
      { 'name' => name, 'value' => row['value'].to_s } if name.present?
    end
  }

  normalizes :title, with: ->(v) { v.strip.presence }

  validates :title, length: { maximum: 128 }
  validates :url, presence: true, length: { maximum: 512 },
                  format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]) }
  validate  :url_not_blocked, if: :url_changed?
  validates :auth_secret, :auth_header, presence: true, if: :auth_enabled?
  validates :auth_header, length: { maximum: 128 }, format: { with: HEADER_NAME_FORMAT }, allow_blank: true
  validate  :auth_header_not_reserved
  validate  :hmac_config_valid, if: :auth_hmac?
  validate  :custom_headers_valid
  validates :team_id, presence: true
  validate  :event_keys_within_allowed_scope, if: :custom?

  before_validation :clear_auth, if: :auth_none?
  before_validation :normalize_hmac_config
  before_save :reset_failures, if: -> { will_save_change_to_active?(to: true) }

  has_many :deliveries, -> { where(channel: 'webhook', target_type: 'WebHook') },
           class_name:  'NotifyDelivery',
           foreign_key: :target_id,
           dependent:   :destroy

  scope :active,    -> { where(active: true) }
  scope :for_event, ->(key) { active.where('event_keys @> ARRAY[?]::text[]', key) }

  # Title, or the URL host for hooks that were never named
  def display_title
    title.presence || URI.parse(url.to_s).host.presence || url
  rescue URI::InvalidURIError
    url
  end

  def repo_level? = repo_id.present?

  # :repo or :team; decides which events the hook may subscribe to
  def level = repo_level? ? :repo : :team

  def auth_enabled? = auth_token? || auth_hmac?

  def hmac_config = HMAC_DEFAULTS.merge(auth_config.to_h.slice(*HMAC_DEFAULTS.keys).compact_blank)

  # Headers added to one delivery. context: { timestamp:, delivery_id:, event: },
  # computed once by the dispatcher so the signature and custom headers agree.
  def request_headers(body, context)
    vars = context.transform_keys(&:to_s).transform_values(&:to_s)
    headers = custom_headers.to_a.to_h { |h| [ h['name'], render_template(h['value'], vars) ] }
    headers.merge(auth_headers(body, vars))
  end

  # Header names whose values must not be logged
  def sensitive_headers = [ auth_header, *custom_headers.to_a.pluck('name') ].compact

  def auto_disabled? = !active? && disabled_at.present?

  # Called by Dispatcher::DeliveryJob once a delivery succeeded
  def delivery_succeeded!
    update_columns(consecutive_failures: 0) if consecutive_failures.positive?
  end

  # Called by Dispatcher::DeliveryJob once a delivery failed its last retry
  def delivery_failed!
    self.class.where(id:).update_all('consecutive_failures = consecutive_failures + 1')
    reload
    return unless active? && consecutive_failures >= AUTO_DISABLE_THRESHOLD

    update_columns(active: false, disabled_at: Time.current)
  end

  private

  # token: the secret is sent verbatim as the header value (e.g. "Bearer xxx")
  # hmac:  value_template with {signature} = HMAC(secret, rendered sign_template)
  def auth_headers(body, vars)
    case auth_type
    when 'token'
      { auth_header => auth_secret }
    when 'hmac'
      cfg     = hmac_config
      message = render_template(cfg['sign_template'], vars.merge('body' => body))
      raw     = OpenSSL::HMAC.digest(cfg['algorithm'].upcase, auth_secret, message)
      sig     = cfg['encoding'] == 'base64' ? Base64.strict_encode64(raw) : raw.unpack1('H*')
      { auth_header => render_template(cfg['value_template'], vars.merge('signature' => sig)) }
    else
      {}
    end
  end

  # Single pass so values substituted in are never re-expanded
  def render_template(template, vars)
    template.to_s.gsub(/\{(\w+)\}/) { vars.fetch(Regexp.last_match(1), Regexp.last_match(0)) }
  end


  def reset_failures
    self.consecutive_failures = 0
    self.disabled_at = nil
  end

  def clear_auth
    self.auth_header = nil
    self.auth_secret = nil
  end

  # Persist the full effective HMAC options; drop them for other auth types
  def normalize_hmac_config
    self.auth_config = auth_hmac? ? hmac_config : {}
  end

  # Same rule as delivery time (which still re-checks, against DNS changes),
  # so a hook pointing at loopback / private addresses is never saved
  def url_not_blocked
    return if errors.include?(:url) || url.blank?

    errors.add(:url, :is_forbidden_host) if Dispatcher::HttpDelivery.blocked?(url)
  end

  def auth_header_not_reserved
    return if auth_header.blank? || RESERVED_HEADERS.exclude?(auth_header.downcase)

    errors.add(:auth_header, :exclusion)
  end

  def hmac_config_valid
    cfg = hmac_config
    errors.add(:auth_config, :inclusion) unless HMAC_ALGORITHMS.include?(cfg['algorithm']) && HMAC_ENCODINGS.include?(cfg['encoding'])
    errors.add(:auth_config, :invalid) unless cfg['sign_template'].include?('{body}') && cfg['value_template'].include?('{signature}')
  end

  def custom_headers_valid
    rows  = custom_headers.to_a
    names = rows.map { |h| h['name'].downcase }
    return errors.add(:custom_headers, :too_long, count: MAX_CUSTOM_HEADERS) if rows.size > MAX_CUSTOM_HEADERS

    invalid = rows.any? { |h| !h['name'].match?(HEADER_NAME_FORMAT) || h['name'].size > 128 || h['value'].size > 1024 || h['value'].match?(/[\r\n]/) }
    clash   = (names & RESERVED_HEADERS).any? || names.uniq.size != names.size ||
              (auth_enabled? && auth_header.present? && names.include?(auth_header.downcase))
    errors.add(:custom_headers, :invalid) if invalid || clash
  end

  def event_keys_within_allowed_scope
    allowed = EventBus::Registry.subscribable_keys(level)
    blocked = event_keys - allowed
    errors.add(:event_keys, "contains non-subscribable events: #{blocked.join(', ')}") if blocked.any?
  end
end
