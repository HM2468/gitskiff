# frozen_string_literal: true

# == Schema Information
#
# Table name: gpg_keys
#
#  id            :integer          not null, primary key
#  fingerprint   :text
#  key           :text
#  primary_keyid :text
#  created_at    :datetime
#  updated_at    :datetime
#  user_id       :integer
#
# Indexes
#
#  index_gpg_keys_on_fingerprint    (fingerprint) UNIQUE
#  index_gpg_keys_on_primary_keyid  (primary_keyid) UNIQUE
#  index_gpg_keys_on_user_id        (user_id)
#

class GpgKey < ActiveRecord::Base
  KEY_PREFIX           = '-----BEGIN PGP PUBLIC KEY BLOCK-----'
  KEY_SUFFIX           = '-----END PGP PUBLIC KEY BLOCK-----'
  GITHUB_PRIMARY_KEYID = '4AEE18F83AFDEB23'
  GITSKIFF_PRIMARY_KEYID  = '0000000000000000'
  PLATFORMS            = [ GITHUB_PRIMARY_KEYID, GITSKIFF_PRIMARY_KEYID ]

  belongs_to :user
  has_many :gpg_signatures
  has_many :subkeys, class_name: 'GpgKeySubkey', dependent: :destroy

  scope :with_subkeys, -> { includes(:subkeys) }

  validates :user, presence: true
  validates :key, presence: true,
            format: {
              with: /\A#{KEY_PREFIX}((?!#{KEY_PREFIX})(?!#{KEY_SUFFIX}).)+#{KEY_SUFFIX}\Z/m,
              message: :format, key_prefix: KEY_PREFIX, key_suffix: KEY_SUFFIX
            }
  validates :fingerprint,
            presence: true,
            uniqueness: true,
            # only validate when the "key" is valid, as we don't want the user to show
            # the error about the fingerprint
            unless: -> { errors.has_key?(:key) }
  validates :primary_keyid,
            presence: true,
            uniqueness: true,
            # only validate when the "key" is valid, as we don't want the user to show
            # the error about the primary_keyid
            unless: -> { errors.has_key?(:key) }

  before_validation :extract_fingerprint, :extract_primary_keyid
  after_commit :update_invalid_gpg_signatures, on: :create
  after_commit :refresh_cache, on: %i[create destroy]
  after_create :generate_subkeys

  def primary_keyid
    super.try(:upcase)
  end
  alias_method :keyid, :primary_keyid

  def fingerprint
    super.try(:upcase)
  end

  def key=(value)
    super(value.try(:strip))
  end

  def keyids
    [ keyid ].concat(subkeys.map(&:keyid))
  end

  def user_infos
    @user_infos ||= Gitskiff::Gpg.user_infos_from_key(key)
  end

  def verified_user_infos
    user_infos.select do |user_info|
      user.verified_email?(user_info[:email])
    end
  end

  def emails_with_verified_status
    user_infos.map do |user_info|
      [
        user_info[:email],
        user.verified_email?(user_info[:email])
      ]
    end.to_h
  end

  def verified?
    emails_with_verified_status.values.any?
  end

  def verified_and_belongs_to_email?(email)
    emails_with_verified_status.fetch(email.downcase, false)
  end

  def update_invalid_gpg_signatures
    InvalidGpgSignatureUpdateWorker.perform_async(self.id) if self.persisted?
  end

  def revoke
    GpgSignature
      .with_key_and_subkeys(self)
      .where('verification_status <> ?', GpgSignature.verification_status.find_value(:unknown_key).value)
      .update_all(
        gpg_key_id: nil,
        gpg_key_subkey_id: nil,
        verification_status: GpgSignature.verification_status.find_value(:unknown_key).value,
        updated_at: Time.zone.now
      )

    destroy
  end

  private

  def extract_fingerprint
    # we can assume that the result only contains one item as the validation
    # only allows one key
    self.fingerprint = Gitskiff::Gpg.fingerprints_from_key(key).first
  end

  def extract_primary_keyid
    # we can assume that the result only contains one item as the validation
    # only allows one key
    self.primary_keyid = Gitskiff::Gpg.primary_keyids_from_key(key).first
  end

  def generate_subkeys
    gpg_subkeys = Gitskiff::Gpg.subkeys_from_key(key)

    gpg_subkeys[primary_keyid] && gpg_subkeys[primary_keyid].each do |subkey_data|
      subkeys.create!(keyid: subkey_data[:keyid], fingerprint: subkey_data[:fingerprint])
    end
  end

  def refresh_cache
    Rails.cache.delete(user.gpg_cache_key)
  end
end
