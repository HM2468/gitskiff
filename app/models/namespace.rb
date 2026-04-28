# encoding: utf-8

# == Schema Information
#
# Table name: namespaces(Namespaces)
#
#  id             :integer          not null, primary key
#  address        :string(191)
#  avatar         :string(191)
#  complete_name  :string(191)
#  complete_path  :string(191)
#  description    :string(191)      default("")
#  email          :string(191)
#  from           :string(100)
#  initial_branch :string(191)      default("master")
#  level          :integer          default(0)
#  location       :string(191)
#  name           :string(191)
#  outsourced     :boolean          default(FALSE)
#  path           :string(191)
#  public         :boolean          default(TRUE)
#  type           :string(20)
#  url            :string(191)
#  created_at     :datetime
#  updated_at     :datetime
#  owner_id       :integer          not null
#  parent_id      :integer          default(0), not null
#  team_id        :integer          default(0), not null
#
# Indexes
#
#  index_namespaces_on_complete_path             (complete_path) UNIQUE
#  index_namespaces_on_name                      (name)
#  index_namespaces_on_owner_id_and_team_id      (owner_id,team_id)
#  index_namespaces_on_parent_id                 (parent_id)
#  index_namespaces_on_parent_id_and_updated_at  (parent_id,updated_at)
#  index_namespaces_on_path_new                  (path)
#  index_namespaces_on_team_id                   (team_id)
#

class Namespace < ActiveRecord::Base
  # STI: gracefully fall back to Namespace for removed subclasses (e.g. Group)
  def self.find_sti_class(type_name)
    super
  rescue NameError, ActiveRecord::SubclassNotFound
    self
  end

  include CacheModel
  extend Gitskiff::PathAdapter
  include Routable

  include HasAvatar

  DEFAULT_PRIVATE_REPO_LIMIT = 1000
  NUMBER_OF_ANCESTORS_ALLOWED = 5

  def self.number_of_ancestors_allowed
    NUMBER_OF_ANCESTORS_ALLOWED
  end

  CACHE_VERSION = 9
  attr_accessor :skip_mailer

  belongs_to :parent, class_name: 'Namespace'
  has_many :children, class_name: 'Namespace', foreign_key: :parent_id
  has_many :member_applications, as: :destination, dependent: :delete_all
  has_many :repos
  has_many :namespace_repos, foreign_key: 'namespace_id', class_name: 'Repo'
  has_many :members, foreign_key: :team_id
  has_many :oauth_applications, foreign_key: 'team_id', dependent: :destroy
  has_many :path_histories, class_name: 'ResourcePathHistories::NamespacePathHistory'
  belongs_to :owner, class_name: 'User'
  belongs_to :team
  validates :owner, presence: true
  validates :name, presence: true, length: { maximum: 191 }
  validates :name, format: { with: Gitskiff::Regex.group_name_regex, message: :forbidden }, if: :name_changed?
  validates :description, length: { maximum: 255 }
  validates :email, length: { maximum: 191 }
  validates :path, presence: true, exclusion: { in: Gitskiff::PathRegex::TOP_LEVEL_ROUTES, message: :exclusion }
  validate :namespace_path_validate, if: -> { path_changed? }
  validate :check_branch_name

  delegate :name, to: :owner, allow_nil: true, prefix: true

  before_validation do
    self.name &&= self.name.strip
  end

  before_create :on_namespace_before_create

  after_update :move_dir, if: :path_changed?
  after_create :on_namespace_after_create
  after_destroy :on_namespace_after_destroy
  after_commit :on_namespace_commit

  scope :root, -> { where('type IS NULL') }
  scope :belong_to_team, -> { where('team_id != 0') }
  scope :recent, -> { order('"namespaces".created_at DESC') }

  PATH_ERROR_CODE = {
    valid_path:   0,
    path_blank:   1,
    path_length:  2,
    path_format:  3,
    path_existed: 4
  }

  #
  def self.find_by_path(path)
    namespace = find_by(complete_path: path)
    return namespace if namespace != nil

    reloaded_path = ResourcePathHistories::NamespacePathHistory.get_current_path_by_history(path)
    path = reloaded_path if reloaded_path.present?
    find_by(complete_path: path)
  end

  def self.exist_path?(path)
    find_by(complete_path: path).present?
  end

  def self.find_by_id(id)
    find_by(id: id.to_i)
  end

  def self.find_by_owner_id_and_type_nil(owner_id)
    find_by(owner_id: owner_id.to_i, type: nil)
  end

  def self.find_by(*args)
    super(*args)
  end

  def namespace_path_validate
    return errors.add(:path, :first_forbidden) unless Gitskiff::Regex.path_regex =~ path

    if new_record?
      errors.add(:path, :second_forbidden) unless Gitskiff::Regex.front_path_regex =~ path
    end
  end

  def full_path(dir_name)
    raise ArgumentError.new("Directory name can't be blank") if dir_name.blank?
    File.join(Settings.gitskiff['repos_path'], dir_name)
  end

  def self.search(query)
    where('namespaces.email LIKE :query OR namespaces.name LIKE :query', query: "%#{query.strip}%")
  end

  def self.belong_to_charged_team?(path)
    namespace = Namespace.find_by(complete_path: path)
    namespace.present? && namespace.in_charged_team?
  end

  def avatar_url
    v = read_attribute(:avatar).presence
    v&.start_with?('/') ? v : nil
  end

  def to_param
    complete_path
  end

  def human_name
    owner.name
  end

  def private_user_ids
    @private_user_ids ||= repos.joins(:users_repos).where(repos: { team_id: 0, visibility: 'private' }).uniq.pluck('users_repos.user_id')
  end

  def team_private_user_ids(type = :all)
    p_s = repos.joins(:users_repos).where(repos: { team_id: id, visibility: [ 'private', 'internal' ] })
    case type
    when :viewer
      p_s = p_s.where('users_repos.repo_access = ?', UsersRepo::VIEWER)
    when :developer
      p_s = p_s.where('users_repos.repo_access > ?', UsersRepo::VIEWER)
    end
    p_s.uniq.pluck('users_repos.user_id')
  end

  def self.check_valid_path(path, path_was = nil)
    return [ false, 'Address cannot be empty', PATH_ERROR_CODE[:path_blank] ] if path.blank?
    return [ false, 'Address only supports 2 to 35 characters', PATH_ERROR_CODE[:path_length] ] if (2..35).exclude?(path.length)
    return [ false, 'The address only allows letters, numbers, underscores (_), hyphens (-), at least 2 characters long, must start with a letter, and cannot end with a special character.', PATH_ERROR_CODE[:path_format] ] if Gitskiff::Regex.front_path_regex !~ path
    if Gitskiff::PathRegex::TOP_LEVEL_ROUTES.include?(path) ||
       User.exist_username?(path) ||
       Namespace.exist_path?(path) ||
      Rails.cache.get("namespace_retains_#{path.downcase}") == '1'
      return [ false, 'Address already exists', PATH_ERROR_CODE[:path_existed] ]
    end
    if path_was.present? && Rails.cache.get("limit_namespace_frq_#{path_was.downcase}") == '1'
      return [ false, 'The team namespace can be modified again after two hours' ]

    end

    [ true, 'Address valid', PATH_ERROR_CODE[:valid_path] ]
  end

  def team?
    self.type == 'Team'
  end

  def personal?
    self.type.blank?
  end

  def move_dir
    Gitskiff::AppLogger.info "ChangeUsername:was - #{path_was} - now - #{path}"
    # If repositories moved successfully we need to remove old satellites
    # and send update instructions to users.
    # However we cannot allow rollback since we moved namespace dir
    # So we basically we mute exceptions in next actions
    begin
      send_update_instructions unless skip_mailer
      update_pages_after_changing_path
    rescue => e
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e} - #{path_was} - now - #{path}"
      # Returning false does not rolback after_* transaction but gives
      # us information about failing some of tasks
      false
    ensure
      Rails.cache.setex("namespace_retains_#{path_was.downcase}", 10.minutes, '1')
      Rails.cache.setex("limit_namespace_frq_#{path.downcase}", 2.hours, '1') if self.team?
    end
  end

  def update_pages_after_changing_path
    namespace_repos.joins(:page).includes(:page).each do |repo|
      repo.page.try(:update_page, path_was.downcase, path.downcase)
    end
  end

  def send_update_instructions
    receive_ids = namespace_repos.joins(:users_repos).pluck('users_repos.user_id').uniq
    receive_ids.each do |receive_id|
      Notify.delay.namespace_path_was_changed(receive_id, self.id)
    end
  end

  def in_team?
    self.team_id.to_i > 0 && self.type.present? && self.team.present?
  end

  def in_charged_team?
    in_team?
  end

  def in_verified_team?
    in_team?
  end

  def can_create_repo?
    true
  end

  def web_url
    [ Gitskiff.config.gitskiff.url, to_param ].join('/')
  end

  def visible_repos(user)
    joined_ids = user.is_a?(User) ? repos.joins(:users_repos).where(visibility: [ 'internal', 'private' ], users_repos: { user_id: user.id }).pluck('repos.id') : []

    if joined_ids.blank?
      repos.where(visibility: 'public')
    else
      repos.where(id: (joined_ids + repos.where(visibility: 'public').pluck(:id)).uniq)
    end
  end

  def repo_transfer_key
    "repo_transfer_#{id}"
  end

  def incr_transfer_count
    Rails.cache.incr(repo_transfer_key)
    Rails.cache.expire(repo_transfer_key, Gitskiff::GitalyClient.max_timeout)
  end

  def decr_transfer_count
    Rails.cache.decr(repo_transfer_key)
  end

  def repo_in_fetch_num
    namespace_repos.select { |p| p.in_fetch != nil }.length
  end

  def repo_in_transfer_out_num
    Rails.cache.get(repo_transfer_key).to_i
  end

  def can_close_source_repo?
    private_repo_count < private_repo_limit
  end

  def repo_conflict_with(target_repo)
    Repo.where(namespace_id: id).find_by('"repos".name=? OR "repos".path=?', target_repo.name, target_repo.path)
  end

  # locate path history
  def save_path_history(previous_path)
    begin
      ActiveRecord::Base.transaction do
        # record the renamed path, path
        ResourcePathHistories::NamespacePathHistory.save_space_path(self, previous_path)

        # record repos' path of space
        ResourcePathHistories::RepoPathHistory.save_space_repos_paths(self, previous_path) unless self.repos.empty?
      end
    rescue => e
      # use sentry here
    end
  end

  class << self
    def teams_and_groups_related_to_me(user)
      team_ids = TeamMember.teams_ids_with_cache(user)
      find(team_ids)
    end
  end

  private

  def on_namespace_before_create
    self.initial_branch = 'main'
    return if address.present?

    if team_id == Team::OPENHARMONY_ID
      self.address = team&.address
    end
    self.address ||= Setting.get_random_new_namespace_route
  end

  def on_namespace_after_create
    if type == 'Team'
      if Rails.cache.exist?(Team::ADMIN_TEAMS_LIST_KEY)
        value = Rails.cache.read(Team::ADMIN_TEAMS_LIST_KEY)
        Rails.cache.write(Team::ADMIN_TEAMS_LIST_KEY, value.to_i + 1)
      end
    end
  end

  def on_namespace_after_destroy
    if type == 'Team'
      if Rails.cache.exist?(Team::ADMIN_TEAMS_LIST_KEY)
        value = Rails.cache.read(Team::ADMIN_TEAMS_LIST_KEY)
        Rails.cache.write(Team::ADMIN_TEAMS_LIST_KEY, value.to_i - 1)
      end
    end

    repos.destroy_all
  end

  def on_namespace_commit
    prev_changes = previous_changes
    if transaction_include_any_action?([ :destroy ])
      Notify.delay.team_destroy(self) if is_a?(Team) && !skip_destroy_notification
    end

    record_path_history_async(prev_changes)
  end

  def record_path_history_async(prev_changes)
    record_option = namespace_get_action
    NamespacePathHistoryWorker.perform_async(:record_path_history, id, prev_changes, path, record_option) unless record_option.blank?
  rescue => e
    # use sentry here
  end

  def namespace_get_action
    if transaction_include_any_action?([ :destroy ])
      :destroy
    elsif transaction_include_any_action?([ :update ])
      :update
    elsif transaction_include_any_action?([ :create ])
      :create
    else
      ''
    end
  end

  def private_repo_limit
    owner.present? ? owner.private_count : DEFAULT_PRIVATE_REPO_LIMIT
  end

  def private_repo_count
    repos.select(:id).where(visibility: 'private').count
  end

  def gitaly_namespace_client
    @gitaly_namespace_client ||= Gitskiff::GitalyClient::NamespaceService.new(address)
  end

  def check_branch_name
    valid_branch = Gitskiff::GitRefValidator.validate(self.initial_branch)
    unless valid_branch
      errors.add(:name, 'Invalid Branch Name')
    end
  end
end
