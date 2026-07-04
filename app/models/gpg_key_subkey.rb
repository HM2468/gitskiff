# == Schema Information
#
# Table name: gpg_key_subkeys
#
#  id          :integer          not null, primary key
#  fingerprint :text
#  keyid       :text
#  created_at  :datetime
#  updated_at  :datetime
#  gpg_key_id  :integer
#
# Indexes
#
#  idx_gpg_subkey_key         (gpg_key_id)
#  uq_gpg_subkey_fingerprint  (fingerprint) UNIQUE
#  uq_gpg_subkey_keyid        (keyid) UNIQUE
#

class GpgKeySubkey < ActiveRecord::Base
  belongs_to :gpg_key

  validates :gpg_key_id, presence: true
  validates :fingerprint, presence: true, uniqueness: true
  validates :keyid, presence: true, uniqueness: true

  delegate :key, :user, :user_infos, :verified?, :verified_user_infos,
           :verified_and_belongs_to_email?, to: :gpg_key

  def keyid
    super && super.upcase
  end

  def fingerprint
    super && super.upcase
  end
end
