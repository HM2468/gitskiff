# frozen_string_literal: true

# == Schema Information
#
# Table name: personal_access_tokens(Personal access tokens (API v2 / git over HTTP))
#
#  id           :bigint(8)        not null, primary key
#  expires_at   :datetime
#  last_used_at :datetime
#  name         :string(100)      not null
#  revoked_at   :datetime
#  scopes       :text             default([]), not null, is an Array
#  token_digest :string(64)       not null
#  token_prefix :string(12)       not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  user_id      :integer          not null
#
# Indexes
#
#  idx_pats_token_digest  (token_digest) UNIQUE
#  idx_pats_user          (user_id)
#  idx_pats_user_name     (user_id,name) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class PersonalAccessToken < ActiveRecord::Base
  TOKEN_PREFIX = 'gsk_'
  # Characters of the raw token kept in clear so users can recognise it in the list
  DISPLAY_PREFIX_LENGTH = 8
  MAX_TOKEN_LENGTH = 255
  MAX_PER_USER = 50

  # Scope model: each resource gets at most one access level; a higher level
  # implies every lower one (write => read).
  RESOURCES     = %w[user repo pull_request ticket wiki team attachment].freeze
  ACCESS_LEVELS = { 'read' => 1, 'write' => 2 }.freeze
  SCOPE_FORMAT  = /\A(#{RESOURCES.join('|')}):(#{ACCESS_LEVELS.keys.join('|')})\z/
  # Expiry choices offered by the UI (nil = never)
  EXPIRY_OPTIONS = { '30' => 30.days, '90' => 90.days, '365' => 1.year, 'never' => nil }.freeze
  DEFAULT_EXPIRY = '30'
  LAST_USED_THROTTLE = 1.minute

  belongs_to :user

  # Only set right after creation; never persisted
  attr_reader :raw_token

  normalizes :name, with: ->(v) { v.strip }
  normalizes :scopes, with: ->(v) { Array(v).compact_blank.map(&:to_s).uniq.sort }

  validates :name, presence: true, length: { maximum: 100 }, uniqueness: { scope: :user_id }
  validates :token_digest, presence: true, uniqueness: true
  validate  :scopes_valid
  validate  :per_user_limit, on: :create

  before_validation :generate_token, on: :create

  after_create_commit :publish_created

  scope :active,  -> { where(revoked_at: nil).where('expires_at IS NULL OR expires_at > ?', Time.current) }
  scope :ordered, -> { order(created_at: :desc) }

  class << self
    def digest(raw) = OpenSSL::Digest::SHA256.hexdigest(raw.to_s)

    # Returns the active token matching the raw value, or nil. Legacy tokens
    # (migrated from users.authentication_token) have no gsk_ prefix but are
    # looked up the same way, by digest.
    def authenticate(raw)
      raw = raw.to_s
      return if raw.blank? || raw.size > MAX_TOKEN_LENGTH

      active.includes(:user).find_by(token_digest: digest(raw))
    end

    # git over HTTP: the token must belong to the user and grant repo (wiki for
    # *.wiki repositories) access, read to pull and write to push
    def git_auth?(user, raw, write:, wiki: false)
      pat = authenticate(raw)
      return false unless pat && pat.user_id == user.id && pat.allows?(wiki ? 'wiki' : 'repo', write ? 'write' : 'read')

      pat.touch_last_used!
      true
    end

    # { 'repo' => 'write', ... } from the UI matrix; 'none'/blank entries dropped
    def scopes_from_matrix(matrix)
      matrix.to_h.filter_map do |resource, access|
        "#{resource}:#{access}" if RESOURCES.include?(resource.to_s) && ACCESS_LEVELS.key?(access.to_s)
      end
    end
  end

  def expiry=(choice)
    self.expires_at = EXPIRY_OPTIONS.key?(choice.to_s) ? EXPIRY_OPTIONS[choice.to_s]&.from_now : EXPIRY_OPTIONS[DEFAULT_EXPIRY].from_now
  end

  def revoked? = revoked_at.present?
  def expired? = expires_at.present? && expires_at <= Time.current
  def active?  = !revoked? && !expired?
  def legacy?  = !token_prefix.start_with?(TOKEN_PREFIX)

  def revoke!
    update!(revoked_at: Time.current) unless revoked?
  end

  # Access level granted for a resource ('read' / 'write'), or nil
  def access_for(resource)
    scopes.each do |scope|
      res, access = scope.split(':', 2)
      return access if res == resource.to_s
    end
    nil
  end

  def allows?(resource, access)
    granted = ACCESS_LEVELS[access_for(resource)]
    granted.present? && granted >= ACCESS_LEVELS.fetch(access.to_s)
  end

  # Throttled so a burst of API calls costs at most one write per minute
  def touch_last_used!
    return if last_used_at.present? && last_used_at > LAST_USED_THROTTLE.ago

    update_column(:last_used_at, Time.current)
  end

  private

  def generate_token
    return if token_digest.present?

    @raw_token        = "#{TOKEN_PREFIX}#{SecureRandom.hex(20)}"
    self.token_digest = self.class.digest(@raw_token)
    self.token_prefix = @raw_token.first(DISPLAY_PREFIX_LENGTH)
  end

  def scopes_valid
    return errors.add(:scopes, :blank) if scopes.empty?
    return errors.add(:scopes, :invalid) unless scopes.all? { |s| s.match?(SCOPE_FORMAT) }

    resources = scopes.map { |s| s.split(':', 2).first }
    errors.add(:scopes, :invalid) if resources.uniq.size != resources.size
  end

  def per_user_limit
    return if user.nil? || user.personal_access_tokens.active.count < MAX_PER_USER

    errors.add(:base, :too_many_tokens, count: MAX_PER_USER)
  end

  def publish_created
    metadata = { 'user_id' => user_id, 'token_desc' => name, 'locale' => I18n.locale.to_s }
    EventBus.publish('system.access_token_created', actor: nil, subject: nil, metadata:)
  end
end
