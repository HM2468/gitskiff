# == Schema Information
#
# Table name: emails(User email addresses)
#
#  id                   :integer          not null, primary key
#  confirmation_sent_at :datetime
#  confirmation_token   :string(191)
#  confirmed_at         :datetime
#  email                :string(191)      not null
#  scope                :integer          default(0), not null
#  state                :integer          default("unconfirmed"), not null
#  created_at           :datetime
#  updated_at           :datetime
#  user_id              :integer          not null
#
# Indexes
#
#  index_emails_on_confirmation_token  (confirmation_token) UNIQUE
#  index_emails_on_email_and_state     (email,state)
#  index_emails_on_user_id             (user_id)
#

class Email < ActiveRecord::Base
  enum :state, { unconfirmed: 0, confirmed: 1, used: 2, replace_primary_email: 3 }

  SCOPE = {
    primary:   { value: 0x1,  multi: false },
    committed: { value: 0x2,  multi: false },
    secure:    { value: 0x4,  multi: true  },
    notified:  { value: 0x8,  multi: true  },
    is_public: { value: 0x10, multi: false }
  }.freeze

  VIRTUAL          = '@user.noreply.gitskiff.com'.freeze
  VIRTUAL_LEGACY   = [].freeze.freeze
  ACTIVE_STATES    = [ states[:confirmed], states[:used] ].freeze
  INIT_EMAIL_SCOPE_VALUE = SCOPE.values.sum { |s| s[:value] } - SCOPE[:is_public][:value]

  default_value_for :state, :unconfirmed

  validates :user_id, presence: true, uniqueness: { scope: :email }, on: :create
  validate  :limit_email, :email_valid, on: :create
  validate  :attributes_valid, on: :update

  belongs_to :user, inverse_of: :emails

  after_commit   :send_email_notify, :update_invalid_gpg_signatures
  before_destroy :safe_destroy
  before_update  :ensure_persistent_scope, :replace_user_virtual_email
  after_update   :sync_confirmed_user
  before_create  :init_necessary_attributes_value
  after_create   :add_today_count

  scope :whole,          -> { unscope(where: :state).where(state: states.values) }
  scope :today_created,  -> { where(created_at: Time.now.all_day) }
  scope :confirmed_email, ->(email) { unscope(where: :state).where(email:, state: states[:confirmed]) }
  default_scope { where(state: ACTIVE_STATES) }

  SCOPE.each do |key, cfg|
    scope key, -> { where("scope & #{cfg[:value]} = #{cfg[:value]}") }

    define_method :"#{key}?" do
      scope & cfg[:value] == cfg[:value]
    end

    define_method :"toggle_#{key}" do |bool|
      bit = cfg[:value]
      self.scope = if bool
        key == :primary ? (scope | bit | SCOPE[:secure][:value] | SCOPE[:notified][:value]) : (scope | bit)
                   else
        key == :primary ? (scope & ~bit & ~SCOPE[:secure][:value] & ~SCOPE[:notified][:value]) : (scope & ~bit)
                   end
    end

    define_method :"open_#{key}" do
      return true if send(:"#{key}?")
      send(:"toggle_#{key}", true)
      update_attribute(:scope, scope)
    end

    define_method :"close_#{key}!" do
      return true unless send(:"#{key}?")
      send(:"toggle_#{key}", false)
      update_column(:scope, scope)
    end
  end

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
      is_replacing_primary = replace_primary_email?
      update!(state: :confirmed, confirmed_at: Time.now.utc, confirmation_token: nil)

      if is_replacing_primary
        old_primary = user.primary_email
        toggle_primary(true)
        toggle_committed(true) if old_primary&.committed?
        toggle_is_public(true) if old_primary&.is_public?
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

    if replace_primary_email? && user.emails.where(state: :replace_primary_email).exists?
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
    # Prevent manually rolling an email back to unconfirmed via update
    errors.add(:state, 'Cannot revert a confirmed email to unconfirmed') if state_changed? && unconfirmed?
  end

  def init_necessary_attributes_value
    return if confirmed?

    email.downcase!
    self.confirmation_token    = SecureRandom.urlsafe_base64
    self.confirmation_sent_at  = Time.now
  end

  def send_email_notify
    action = derive_notify_action
    return unless action

    # When destroyed, the association may be unloaded; reload via id to be safe
    owner = destroyed? ? User.find_by(id: user_id) : user
    return unless owner

    addresses = case action
                when 'binding_email'              then [ email ]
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
    if previous_changes.key?('confirmation_sent_at') && !confirmed? && !@skip_send_confirmation_email
      'binding_email'
    elsif previous_changes.key?('confirmed_at')
      'bound_email'
    elsif destroyed? && confirmed?
      'unbound_email'
    end
  end

  def ensure_persistent_scope
    return unless scope_changed?
    raise ActiveRecord::Rollback unless confirmed? || used? || user.is_virtual_email?

    if primary? && (current_primary = user.primary_email) && current_primary.id != id
      user.update_column(:email, email)
      current_primary.close_primary!
    end

    if committed? && (current_committed = user.committed_email) && current_committed.id != id
      current_committed.close_committed!
    end

    if is_public? && (current_public = user.is_public_email) && current_public.id != id
      current_public.close_is_public!
    end
  end

  def sync_confirmed_user
    user.update_column(:confirmed_at, confirmed_at) if confirmed_at_changed? && !user.confirmed_at
  end

  def safe_destroy
    return unless primary? || committed? || secure? || notified?

    errors.add(:email, 'Before unbinding, please transfer the functionality of this email')
    raise ActiveRecord::Rollback
  end

  def update_invalid_gpg_signatures
    user.update_invalid_gpg_signatures if previous_changes.key?('confirmed_at') && confirmed?
  end

  def replace_user_virtual_email
    return unless confirmed_at_changed?
    return unless user.is_virtual_email?
    return if user.primary_email

    self.scope = INIT_EMAIL_SCOPE_VALUE
    user.update_column(:email, email)
  end
end
