# encoding: utf-8

# == Schema Information
#
# Table name: keys(SSH public keys)
#
#  id                 :integer          not null, primary key
#  fingerprint        :string(191)
#  key                :text
#  key_content        :text
#  key_owner          :string(191)      default("")
#  key_salt           :string(255)
#  key_type           :string(191)
#  last_visited_at    :datetime
#  sha256_fingerprint :string(191)
#  title              :string(255)
#  type               :string(191)
#  used_count         :integer          default(0), not null
#  created_at         :datetime
#  updated_at         :datetime
#  user_id            :integer
#
# Indexes
#
#  index_keys_on_fingerprint         (fingerprint)
#  index_keys_on_key                 (key)
#  index_keys_on_key_content         (key_content)
#  index_keys_on_sha256_fingerprint  (sha256_fingerprint) UNIQUE
#  index_keys_on_user_id             (user_id)
#

class Key < ActiveRecord::Base
  belongs_to :user
  has_one :statistics_key, dependent: :destroy

  before_validation :strip_white_space, :generate_fingerprint

  validates_with KeyValidator
  validates :key, presence: true, length: { maximum: 5000 }, format: { with: /(ssh|ecdsa)-(sha2)?.{3,9} \S{20,}/ }
  validates :title, presence: true, length: { maximum: 255 }
  validates :used_count, numericality: { allow_nil: true, greater_than_or_equal_to: 0 }

  delegate :name, :email, to: :user, prefix: true

  before_save :split_key_column
  after_create :generate_statistic_key
  after_commit :on_key_commit

  def self.search(q)
    if m = q.match(Gitskiff::Regex.ssh_sha256_fingerprint_regex)
      where('keys.sha256_fingerprint = ?', m[:sha256_fingerprint])
    else
      where('keys.title like :title', title: "%#{q}%")
    end
  end

  def strip_white_space
    self.key = self.key.strip unless self.key.blank?
  end

  # repos that has this key
  def repos
    user.authorized_repos
  end

  def shell_id
    "key-#{self.id}"
  end

  def sha256_fingerprint_with_prefix
    "SHA256:#{sha256_fingerprint}"
  end

  def update_visit_async
    # update after 5 minutes
    Rails.cache.fetch("update_key_visit_#{id}", expires_in: 5.minutes) do
      Git::ApiJob.perform_later('update_key_visit', id, Time.now.to_i)
    end
  end

  def update_visit(now = Time.now)
    time = Time.at(now.to_i)
    StatisticsKey.where(key_id: id).update_all(last_visited_at: time)
  end

  private

  def generate_statistic_key
    create_statistics_key(last_visited_at: self.last_visited_at)
  end

  def on_key_commit
    if transaction_include_any_action?([ :create ]) && self.type.blank?
      EventBus.publish('system.ssh_key_added', actor: user, subject: self, team: nil)
    end
  end

  def generate_fingerprint
    self.fingerprint = nil
    return unless SSHKey.valid_ssh_public_key?(key)

    self.fingerprint = SSHKey.md5_fingerprint(key)
    # Trim padding characters from end
    # https://github.com/openssh/openssh-portable/blob/1a4a9cf80f5b92b9d1dadd0bfa8867c04d195391/sshkey.c#L955
    self.sha256_fingerprint = SSHKey.sha256_fingerprint(key).chomp('=')
  end

  def split_key_column
    key = self.key.split
    self.key_type = key[0]
    self.key_content = key[1]
    self.key_salt = key[2]
    self.key_owner = '' if self.key_owner.blank?
  end
end
