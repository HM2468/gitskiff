# == Schema Information
#
# Table name: emails(User email addresses)
#
#  id                   :integer          not null, primary key
#  bits                 :integer          default(0), not null
#  confirmation_sent_at :datetime
#  confirmation_token   :string
#  confirmed_at         :datetime
#  email                :string           not null
#  state                :string           default("pending"), not null
#  created_at           :datetime
#  updated_at           :datetime
#  user_id              :integer          not null
#
# Indexes
#
#  idx_emails_email_state        (email,state)
#  idx_emails_user               (user_id)
#  uq_emails_confirmation_token  (confirmation_token) UNIQUE
#  uq_emails_user_commit         (user_id) UNIQUE WHERE (((bits & 2) <> 0) AND ((state)::text = ANY ((ARRAY['active'::character varying, 'imported'::character varying])::text[])))
#  uq_emails_user_notification   (user_id) UNIQUE WHERE (((bits & 8) <> 0) AND ((state)::text = ANY ((ARRAY['active'::character varying, 'imported'::character varying])::text[])))
#  uq_emails_user_primary        (user_id) UNIQUE WHERE (((bits & 1) <> 0) AND ((state)::text = ANY ((ARRAY['active'::character varying, 'imported'::character varying])::text[])))
#  uq_emails_user_security       (user_id) UNIQUE WHERE (((bits & 4) <> 0) AND ((state)::text = ANY ((ARRAY['active'::character varying, 'imported'::character varying])::text[])))
#

class Email < ActiveRecord::Base
  include Bitfields

  enum :state, { pending: 'pending', active: 'active', imported: 'imported', replacing_primary: 'replacing_primary' }
  bitfield :bits, 1 => :primary, 2 => :commit, 4 => :security, 8 => :notification

  # Default bits for a newly imported email: all roles enabled (1|2|4|8).
  INIT_BITS   = 0xF
  EMAIL_ROLES = %i[ primary commit security notification ].freeze
  MAX_PER_USER = 4

  VIRTUAL       = '@noreply.gitskiff.com'.freeze
  ACTIVE_STATES = [ states[:active], states[:imported] ].freeze

  before_validation :normalize_email, on: :create

  validates :user_id, presence: true, uniqueness: { scope: :email }, on: :create
  validate  :limit_email_count, :validate_email_address, on: :create
  validate  :validate_immutable_attributes, on: :update
  validate  :validate_role_state
  validate  :validate_unique_roles

  belongs_to :user, inverse_of: :emails

  after_commit   :send_email_notify, :update_invalid_gpg_signatures
  before_destroy :prevent_role_email_destroy
  before_update  :sync_primary_email_cache, :replace_user_virtual_email
  after_update   :sync_confirmed_user
  before_create  :init_confirmation_attributes
  after_create   :add_today_count

  scope :whole,          -> { unscope(where: :state).where(state: states.values) }
  scope :without_state,  ->(*s) { unscope(where: :state).where.not(state: s.flatten.map { |st| states[st.to_s] }) }
  scope :active_email, ->(email) { unscope(where: :state).where(email: normalize(email), state: states[:active]) }
  default_scope { where(state: ACTIVE_STATES) }

  # bitfields gem generates: primary?, commit?, security?, notification? predicates,
  # primary=/commit=/security=/notification= setters, and
  # Email.primary / .commit / .security / .notification scopes.

  # Setting primary also enables security + notification (and vice versa when clearing).
  def set_primary(bool)
    self.primary      = bool
    self.security     = bool
    self.notification = bool
  end

  def open_primary
    open_roles!(:primary, :security, :notification)
  end

  def open_commit
    open_roles!(:commit)
  end

  def open_security
    open_roles!(:security)
  end

  def open_notification
    open_roles!(:notification)
  end

  def close_primary!
    close_roles!(:primary, :security, :notification)
  end

  def close_commit!
    close_roles!(:commit)
  end

  def close_security!
    close_roles!(:security)
  end

  def close_notification!
    close_roles!(:notification)
  end

  # Public instance methods

  def initialize(*args, &block)
    @skip_send_confirmation_email = false
    super
  end

  def self.find_active_by_email(email)
    find_by(state: ACTIVE_STATES, email: normalize(email))
  end

  def self.display_email(email)
    return email if email.blank?

    prefix, separator, suffix = email.to_s.partition('@')
    return email if separator.blank?

    keep = [ prefix.size - 1, 4 ].min
    "#{prefix[0, keep]}#{'*' * (prefix.size - keep)}@#{suffix}"
  end

  def self.normalize(email)
    email.to_s.strip.downcase
  end

  def resend_email
    if self.class.unscoped.active_email(email).exists?
      errors.add(:email, 'This email is already linked')
      false
    else
      @skip_send_confirmation_email = false
      update_attribute(:confirmation_sent_at, Time.current)
    end
  end

  def confirm!
    self.class.transaction do
      is_replacing_primary = replacing_primary?
      old_primary = user.primary_email if is_replacing_primary
      inherit_commit = old_primary&.commit?

      update!(state: :active, confirmed_at: Time.current.utc, confirmation_token: nil)

      if is_replacing_primary
        old_primary&.close_primary!
        old_primary&.close_commit! if inherit_commit

        set_primary(true)
        self.commit = true if inherit_commit
        save!

        old_primary&.reload&.destroy!
      end
    end
    true
  rescue => ex
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}"
    false
  end

  def skip_send_confirmation_email(bool)
    @skip_send_confirmation_email = !!bool
  end

  def add_today_count
    Rails.cache.increment(redis_key)
  end

  def get_today_count
    Rails.cache.read(redis_key, raw: true).to_i
  end

  def redis_key
    "email:send_count:#{email}:#{Date.current}"
  end

  private

  def normalize_email
    self.email = self.class.normalize(email)
  end

  def limit_email_count
    if user.emails.whole.size >= MAX_PER_USER
      errors.add(:email, 'Email limit has been reached')
    end

    if replacing_primary? && user.emails.where(state: :replacing_primary).exists?
      errors.add(:email, 'Replacement email already exists')
    end
  end

  def validate_email_address
    result = Auth::EmailVerifyService.new(email).call
    errors.add(:email, result.message) if result.error?
  end

  def validate_immutable_attributes
    errors.add(:base,  'Cannot modify sensitive properties') if user_id_changed? || email_changed?
    errors.add(:state, 'Cannot revert an active email to pending') if state_changed? && pending?
  end

  def validate_role_state
    return if bits.to_i.zero?
    return if active? || imported? || user&.virtual_email?

    errors.add(:bits, 'can only be assigned to active emails')
  end

  def validate_unique_roles
    return if user.blank?

    EMAIL_ROLES.each do |role|
      next unless public_send("#{role}?")
      next unless sibling_emails.public_send(role).exists?

      errors.add(:bits, "#{role} email already exists")
    end
  end

  def init_confirmation_attributes
    return if active? || imported?

    self.confirmation_token   = SecureRandom.urlsafe_base64
    self.confirmation_sent_at = Time.current
  end

  def send_email_notify
    action = derive_notify_action
    return unless action

    # When destroyed, the association may be unloaded; reload via id to be safe
    owner = destroyed? ? User.find_by(id: user_id) : user
    return unless owner

    addresses = case action
                when 'binding_email'                then [ email ]
                when 'bound_email', 'unbound_email' then [ email, owner.email ].uniq
                end

    EventBus.publish(
      'system.email_binding',
      actor:    nil,
      subject:  nil,
      metadata: {
        'user_id'         => owner.id,
        'email_id'        => id,
        'action'          => action,
        'email_addresses' => addresses
      }
    )
  end

  def derive_notify_action
    if previous_changes.key?('confirmation_sent_at') && !active? && !@skip_send_confirmation_email
      'binding_email'
    elsif previous_changes.key?('confirmed_at')
      'bound_email'
    elsif destroyed? && active?
      'unbound_email'
    end
  end

  def sync_primary_email_cache
    return unless bits_changed?

    user.update_column(:email, email) if primary?
  end

  def sync_confirmed_user
    user.update_column(:confirmed_at, confirmed_at) if saved_change_to_confirmed_at? && !user.confirmed_at
  end

  def prevent_role_email_destroy
    return unless primary? || commit? || security? || notification?

    errors.add(:email, 'Before unbinding, please transfer the functionality of this email')
    raise ActiveRecord::Rollback
  end

  def update_invalid_gpg_signatures
    user.update_invalid_gpg_signatures if previous_changes.key?('confirmed_at') && active?
  end

  def replace_user_virtual_email
    return unless confirmed_at_changed?
    return unless user.virtual_email?
    return if user.primary_email

    self.bits = INIT_BITS
    user.update_column(:email, email)
  end

  def open_roles!(*roles)
    normalized_roles = normalize_roles(roles)

    self.class.transaction do
      close_roles_on_siblings!(normalized_roles)
      normalized_roles.each { |role| public_send("#{role}=", true) }
      save!
    end

    true
  rescue ActiveRecord::RecordInvalid
    # errors stay on the record for the caller (e.g. a role on a pending email)
    false
  end

  def close_roles!(*roles)
    normalized_roles = normalize_roles(roles)
    return true if normalized_roles.none? { |role| public_send("#{role}?") }

    normalized_roles.each { |role| public_send("#{role}=", false) }
    update_column(:bits, bits)
    true
  end
  # Called on sibling emails (close_roles_on_siblings!), so not private
  protected :close_roles!

  def close_roles_on_siblings!(roles)
    roles.each do |role|
      sibling_emails.public_send(role).find_each do |email|
        email.close_roles!(role)
      end
    end
  end

  def normalize_roles(roles)
    roles.flatten.map(&:to_sym).tap do |normalized_roles|
      unknown_roles = normalized_roles - EMAIL_ROLES
      raise ArgumentError, "Unknown email roles: #{unknown_roles.join(', ')}" if unknown_roles.present?
    end
  end

  def sibling_emails
    user.emails.where.not(id:)
  end
end
