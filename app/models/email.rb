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
#  uq_emails_user_commit         (user_id) UNIQUE WHERE (((bits & 2) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))
#  uq_emails_user_notification   (user_id) UNIQUE WHERE (((bits & 8) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))
#  uq_emails_user_primary        (user_id) UNIQUE WHERE (((bits & 1) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))
#  uq_emails_user_security       (user_id) UNIQUE WHERE (((bits & 4) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))
#

# One address of a user. A pending address proves itself through the link of
# its verification mail; only verified addresses (active, or imported for the
# signup address) can log in, hold roles or block the address for others.
# Each role is held by exactly one verified address (the uq_emails_user_*
# indexes) and moves on its own: primary is the account address, commit the
# author of web commits, security receives password and security mail,
# notification the product notifications.
class Email < ActiveRecord::Base
  include Bitfields

  enum :state, { pending: 'pending', active: 'active', imported: 'imported' }
  bitfield :bits, 1 => :primary, 2 => :commit, 4 => :security, 8 => :notification

  # The first address of a new account holds every role (1|2|4|8).
  INIT_BITS    = 0xF
  EMAIL_ROLES  = %i[ primary commit security notification ].freeze
  MAX_PER_USER = 4
  # Verification mails per address and day (adding plus resending), and the
  # pause between two of them: the address may belong to someone else.
  MAX_DAILY_SENDS = 5
  RESEND_INTERVAL = 1.minute

  VIRTUAL       = '@noreply.gitskiff.com'.freeze
  ACTIVE_STATES = [ states[:active], states[:imported] ].freeze

  before_validation :normalize_email, on: :create

  validates :user_id, presence: true
  validate  :validate_not_added, :limit_email_count, :validate_email_address, on: :create
  validate  :limit_daily_sends, on: :create, if: :pending?
  validate  :validate_immutable_attributes, on: :update
  validate  :validate_role_state
  validate  :validate_unique_roles

  belongs_to :user, inverse_of: :emails

  after_commit   :send_email_notify, :update_invalid_gpg_signatures
  before_destroy :prevent_role_email_destroy, prepend: true
  before_update  :sync_primary_email_cache, :replace_user_virtual_email
  after_update   :sync_confirmed_user
  before_create  :init_confirmation_attributes
  after_create   :record_send, if: :pending?

  scope :whole,         -> { unscope(where: :state).where(state: states.values) }
  scope :without_state, ->(*s) { unscope(where: :state).where.not(state: s.flatten.map { |st| states[st.to_s] }) }
  default_scope { where(state: ACTIVE_STATES) }

  # bitfields gem generates: primary?, commit?, security?, notification? predicates,
  # primary=/commit=/security=/notification= setters, and
  # Email.primary / .commit / .security / .notification scopes.

  def self.find_active_by_email(email)
    find_by(state: ACTIVE_STATES, email: normalize(email))
  end

  def self.normalize(email)
    email.to_s.strip.downcase
  end

  def verified?
    active? || imported?
  end

  def roles
    EMAIL_ROLES.select { |role| public_send("#{role}?") }
  end

  # Moves one role to this address; the address that held it gives it up.
  # False (with errors) when this address cannot hold roles.
  def assign_role!(role)
    role = normalize_role(role)

    self.class.transaction do
      sibling_emails.public_send(role).find_each { |email| email.release_role!(role) }
      public_send("#{role}=", true)
      save!
    end
    true
  rescue ActiveRecord::RecordInvalid
    false
  end

  # A new link for a pending address: the old one stops working and the
  # validity starts again. Limited per address, see MAX_DAILY_SENDS.
  def resend_email
    return fail_with(:already_verified) unless pending?
    return fail_with(:taken) if taken_by_another_user?
    return fail_with(:resend_too_soon, seconds: RESEND_INTERVAL.to_i) if confirmation_sent_at&.after?(RESEND_INTERVAL.ago)
    return fail_with(:daily_limit, count: MAX_DAILY_SENDS) if daily_send_count >= MAX_DAILY_SENDS

    self.confirmation_token   = SecureRandom.urlsafe_base64
    self.confirmation_sent_at = Time.current
    save.tap { |saved| record_send if saved }
  end

  # Verifies the address. A pending address needs a link that has not
  # expired, and the address must not have been verified by another account
  # meanwhile (adding an address does not reserve it).
  def confirm!
    return fail_with(:link_expired) if confirmation_expired?
    return fail_with(:taken) if taken_by_another_user?

    update(state: :active, confirmed_at: Time.current, confirmation_token: nil)
  end

  def confirmation_expired?
    pending? && confirmation_sent_at.present? && confirmation_sent_at.before?(Devise.confirm_within.ago)
  end

  def skip_send_confirmation_email(bool)
    @skip_send_confirmation_email = !!bool
  end

  def daily_send_count
    Rails.cache.read(send_count_key, raw: true).to_i
  end

  protected

  # Called on the sibling that held a role (assign_role!), so not private
  def release_role!(role)
    public_send("#{role}=", false)
    update_column(:bits, bits)
  end

  private

  def fail_with(key, **options)
    errors.add(:base, I18n.t("profiles.emails.errors.#{key}", **options))
    false
  end

  def taken_by_another_user?
    self.class.where(email:).where.not(user_id:).exists?
  end

  def record_send
    Rails.cache.increment(send_count_key, 1, expires_in: 1.day)
  end

  def send_count_key
    "email:send_count:#{email}:#{Date.current}"
  end

  def normalize_email
    self.email = self.class.normalize(email)
  end

  def validate_not_added
    errors.add(:base, I18n.t('profiles.emails.errors.already_added')) if user&.emails&.whole&.exists?(email:)
  end

  def limit_email_count
    return unless user && user.emails.whole.count >= MAX_PER_USER

    errors.add(:base, I18n.t('profiles.emails.limit_reached'))
  end

  def validate_email_address
    result = Auth::EmailVerifyService.new(email).call
    errors.add(:base, result.message) if result.error?
  end

  def limit_daily_sends
    return if daily_send_count < MAX_DAILY_SENDS

    errors.add(:base, I18n.t('profiles.emails.errors.daily_limit', count: MAX_DAILY_SENDS))
  end

  def validate_immutable_attributes
    errors.add(:base, I18n.t('profiles.emails.errors.immutable')) if user_id_changed? || email_changed?
    errors.add(:base, I18n.t('profiles.emails.errors.immutable')) if state_changed? && pending?
  end

  def validate_role_state
    return if bits.to_i.zero?
    return if verified? || user&.virtual_email?

    errors.add(:base, I18n.t('profiles.emails.errors.role_needs_verified'))
  end

  def validate_unique_roles
    return if user.blank?

    EMAIL_ROLES.each do |role|
      next unless public_send("#{role}?")
      next unless sibling_emails.public_send(role).exists?

      errors.add(:base, I18n.t('profiles.emails.errors.role_taken', role: I18n.t("profiles.emails.roles.#{role}.label")))
    end
  end

  def init_confirmation_attributes
    return if verified?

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
                when 'bound_email', 'unbound_email' then [ email, owner.security_email_address ].uniq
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
    if previous_changes.key?('confirmation_sent_at') && !verified? && !@skip_send_confirmation_email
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
    return if roles.empty?

    errors.add(:base, I18n.t('profiles.emails.errors.remove_role_email'))
    throw :abort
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

  def normalize_role(role)
    role.to_sym.tap do |normalized|
      raise ArgumentError, "Unknown email role: #{role}" unless EMAIL_ROLES.include?(normalized)
    end
  end

  def sibling_emails
    user.emails.where.not(id:)
  end
end
