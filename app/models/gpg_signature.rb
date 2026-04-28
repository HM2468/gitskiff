# == Schema Information
#
# Table name: gpg_signatures
#
#  id                    :integer          not null, primary key
#  commit_sha            :text
#  gpg_key_primary_keyid :text
#  gpg_key_user_email    :text
#  gpg_key_user_name     :text
#  type                  :string(30)       default("GpgSignatures::Commit"), not null
#  verification_status   :integer          default("unverified"), not null
#  created_at            :datetime
#  updated_at            :datetime
#  gpg_key_id            :integer
#  gpg_key_subkey_id     :integer
#  repo_id               :integer
#
# Indexes
#
#  index_gpg_signatures_on_commit_sha             (commit_sha) UNIQUE
#  index_gpg_signatures_on_gpg_key_id             (gpg_key_id)
#  index_gpg_signatures_on_gpg_key_primary_keyid  (gpg_key_primary_keyid)
#  index_gpg_signatures_on_gpg_key_subkey_id      (gpg_key_subkey_id)
#  index_gpg_signatures_on_repo_id                (repo_id)
#

class GpgSignature < ActiveRecord::Base
  serialize :st_commit

  extend Enumerize

  enumerize :verification_status, in: {
              unverified: 0,
              verified: 1,
              same_user_different_email: 2,
              other_user: 3,
              unverified_key: 4,
              unknown_key: 5
            }, predicates: true

  belongs_to :repo
  belongs_to :gpg_key
  belongs_to :gpg_key_subkey

  validates :commit_sha, presence: true, uniqueness: true
  validates :repo_id, presence: true
  validates :gpg_key_primary_keyid, presence: true

  def self.with_key_and_subkeys(gpg_key)
    subkey_ids = gpg_key.subkeys.pluck(:id)

    where(
      arel_table[:gpg_key_id].eq(gpg_key.id).or(
        arel_table[:gpg_key_subkey_id].in(subkey_ids)
      )
    )
  end

  def self.safe_create(attributes)
    create_with(attributes).find_or_create_by(commit_sha: attributes[:commit_sha])
  end

  def gpg_key=(model)
    case model
    when GpgKey
      super
    when GpgKeySubkey
      self.gpg_key_subkey = model
    when NilClass
      super
      self.gpg_key_subkey = nil
    end
  end

  def gpg_key
    if gpg_key_id
      super
    elsif gpg_key_subkey_id
      gpg_key_subkey
    end
  end

  def gpg_key_primary_keyid
    super.try(:upcase)
  end

  def commit
    not_implemented
  end

  def gpg_commit
    not_implemented
  end

  def platform?
    GpgKey::PLATFORMS.include?(gpg_key_primary_keyid)
  end

  def platform
    case gpg_key_primary_keyid
    when GpgKey::GITHUB_PRIMARY_KEYID
      'github'
    when GpgKey::GITSKIFF_PRIMARY_KEYID
      'gitskiff'
    else
      ''
    end
  end
end
