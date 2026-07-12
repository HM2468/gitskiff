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
#

class Email < ActiveRecord::Base
  include Bitfields
  bitfield :bits, 1 => :primary, 2 => :commit, 4 => :security, 8 => :notification
  enum :state, { pending: "pending", active: "active", imported: "imported", replacing_primary: "replacing_primary" }

  # Default bits for a newly imported email: all roles enabled.
  INIT_BITS = BIT_PRIMARY | BIT_COMMIT | BIT_SECURITY | BIT_NOTIFICATION

  VIRTUAL          = '@user.noreply.gitskiff.com'.freeze
  VIRTUAL_LEGACY   = [].freeze.freeze
  ACTIVE_STATES    = [ states[:active], states[:imported] ].freeze

  default_value_for :state, :pending

  validates :user_id, presence: true, uniqueness: { scope: :email }, on: :create
  validate  :limit_email, :email_valid, on: :create
  validate  :attributes_valid, on: :update

  belongs_to :user, inverse_of: :emails

  after_commit   :send_email_notify, :update_invalid_gpg_signatures
  before_destroy :safe_destroy
  before_update  :ensure_persistent_bits, :replace_user_virtual_email
  after_update   :sync_confirmed_user
  before_create  :init_necessary_attributes_value
  after_create   :add_today_count

  scope :whole,          -> { unscope(where: :state).where(state: states.values) }
  scope :today_created,  -> { where(created_at: Time.now.all_day) }
  scope :confirmed_email, ->(email) { unscope(where: :state).where(email:, state: states[:active]) }
  default_scope { where(state: ACTIVE_STATES) }

  # bitfields gem generates: primary?, commit?, security?, notification? predicates,
  # primary=/commit=/security=/notification= setters,
  # Email.primary / .commit / .security / .notification scopes,
  # and BIT_PRIMARY / BIT_COMMIT / BIT_SECURITY / BIT_NOTIFICATION constants.

  # Setting primary also enables security + notification (and vice versa when clearing).
  def set_primary(bool)
    self.primary      = bool
    self.security     = bool
    self.notification = bool
  end

  def open_primary
    return true if primary?
    set_primary(true)
    update_attribute(:bits, bits)
  end

  def open_commit
    return true if commit?
    self.commit = true
    update_attribute(:bits, bits)
  end

  def open_security
    return true if security?
    self.security = true
    update_attribute(:bits, bits)
  end

  def open_notification
    return true if notification?
    self.notification = true
    update_attribute(:bits, bits)
  end

  def close_primary!
    return true unless primary?
    set_primary(false)
    update_column(:bits, bits)
  end

  def close_commit!
    return true unless commit?
    self.commit = false
    update_column(:bits, bits)
  end

  def close_security!
    return true unless security?
    self.security = false
    update_column(:bits, bits)
  end

  def close_notification!
    return true unless notification?
    self.notification = false
    update_column(:bits, bits)
  end

  # ── Public instance methods ────────────────────────────────────────────────

  def initialize(*args, &block)
    @skip_send_confirmation_email = false
    super
  end

  def self.find_active_by_email(email)
    find_by(state: ACTIVE_STATES, email:)
  end

  def self.display_email(email)
    return email if email.blank?

    prefix, suffix = email.split('@')
    keep = [ prefix.size - 1, 4 ].min
    "#{prefix[0, keep]}#{'*' * (prefix.size - keep)}@#{suffix}"
  end

  def resend_email
    if self.class.unscoped.confirmed_email(email).exists?
      errors.add(:email, 'This email is already linked')
    else
      @skip_send_confirmation_email = false
      update_attribute(:confirmation_sent_at, Time.now)
    end
  end

  def confirm!
    self.class.transaction do
      is_replacing_primary = replacing_primary?
      update!(state: :active, confirmed_at: Time.now.utc, confirmation_token: nil)

      if is_replacing_primary
        old_primary = user.primary_email
        set_primary(true)
        self.commit = true if old_primary&.commit?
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
    "email:send_count:#{email}:#{Date.today}"
  end

  private

  def limit_email
    if user.emails.whole.size >= Settings.multi_email.max_sum
      errors.add(:email, 'Email limit has been reached')
    end

    if replacing_primary? && user.emails.where(state: :replacing_primary).exists?
      errors.add(:email, 'Replacement email already exists')
    end
  end

  def email_valid
    return errors.add(:email, 'Email cannot be empty') if email.nil?

    result = Auth::EmailVerifyService.new(email).call
    errors.add(:email, result.message) if result.error?
  end

  def attributes_valid
    errors.add(:base,  'Cannot modify sensitive properties') if user_id_changed? || email_changed?
    # Prevent manually rolling an active email back to pending via update
    errors.add(:state, 'Cannot revert an active email to pending') if state_changed? && pending?
  end

  def init_necessary_attributes_value
    return if active? || imported?

    email.downcase!
    self.confirmation_token   = SecureRandom.urlsafe_base64
    self.confirmation_sent_at = Time.now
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

  def ensure_persistent_bits
    return unless bits_changed?
    raise ActiveRecord::Rollback unless active? || imported? || user.is_virtual_email?

    if primary? && (current_primary = user.primary_email) && current_primary.id != id
      user.update_column(:email, email)
      current_primary.close_primary!
    end

    if commit? && (current_commit = user.commit_email) && current_commit.id != id
      current_commit.close_commit!
    end
  end

  def sync_confirmed_user
    user.update_column(:confirmed_at, confirmed_at) if confirmed_at_changed? && !user.confirmed_at
  end

  def safe_destroy
    return unless primary? || commit? || security? || notification?

    errors.add(:email, 'Before unbinding, please transfer the functionality of this email')
    raise ActiveRecord::Rollback
  end

  def update_invalid_gpg_signatures
    user.update_invalid_gpg_signatures if previous_changes.key?('confirmed_at') && active?
  end

  def replace_user_virtual_email
    return unless confirmed_at_changed?
    return unless user.is_virtual_email?
    return if user.primary_email

    self.bits = INIT_BITS
    user.update_column(:email, email)
  end
end

