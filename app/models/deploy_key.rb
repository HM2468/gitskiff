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

class DeployKey < Key
  has_many :deploy_keys_repos, dependent: :destroy
  has_many :repos, through: :deploy_keys_repos
  has_many :deployed_repos, -> { where('"deploy_keys_repos".enabled = 1') }, through: :deploy_keys_repos, source: :repo

  scope :in_repos, ->(repos) { joins(:deploy_keys_repos).where('deploy_keys_repos.repo_id in (?)', repos) }

  scope :in_team, ->(team) { joins('INNER JOIN deploy_keys_repos ON deploy_keys_repos.deploy_key_id = keys.id INNER JOIN repos on repos.id = deploy_keys_repos.repo_id').
      where('repos.team_id = ? AND deploy_keys_repos.enabled = 1', team.id).group('keys.id') }

  scope :recent, -> { order('"keys".created_at DESC') }

  def pages?
    key_owner == 'pages'
  end

  def system?
    system_owners = %w[ci pages gitskiff]
    system_owners.include?(key_owner)
  end

  def first_repo
    @first_repo ||= repos.limit(1).to_a.first
  end

  def create_team_log(action, team, current_user, key = nil)
    return if action.blank? || team.blank? || current_user.blank?
    actions = { create: TeamLog::CREATE, destroy: TeamLog::DELETE }
    action_number = actions[action.to_sym]
    return if action_number.blank?

    TeamLog.add_log(
      current_user,
      self,
      team,
      action_number,
      self.title
    )
  end
end
