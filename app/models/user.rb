# encoding: utf-8

# == Schema Information
#
# Table name: users(Users)
#
#  id                     :integer          not null, primary key
#  activate_code          :string(100)
#  admin                  :boolean          default(FALSE), not null
#  authen_way             :string(191)      default("database"), not null
#  authentication_token   :string(64)
#  authentication_type    :integer          default("not_limit")
#  confirmation_sent_at   :datetime
#  confirmation_token     :string(64)
#  confirmed_at           :datetime
#  current_sign_in_at     :datetime
#  current_sign_in_ip     :string(191)
#  email                  :string(191)
#  encrypted_password     :string(80)
#  failed_attempts        :integer          default(0)
#  forced_out             :boolean          default(FALSE)
#  is_changed_username    :boolean          default(TRUE)
#  last_sign_in_at        :datetime
#  last_sign_in_ip        :string(191)
#  locked_at              :datetime
#  name                   :string(191)
#  need_change_password   :boolean          default(FALSE), not null
#  notification_level     :integer          default(3), not null
#  oauth2_token           :string(100)
#  avatar                 :string(191)
#  private_count          :integer          default(1000)
#  provider               :string(30)
#  public_info            :integer          default(6), not null
#  remember_created_at    :datetime
#  repos_limit            :integer          default(1000)
#  reset_password_sent_at :datetime
#  reset_password_token   :string(64)
#  role                   :integer          default(0)
#  score                  :integer          default(0)
#  session_token          :string(191)
#  sign_in_count          :integer          default(0)
#  state                  :string(20)
#  unconfirmed_email      :string(191)
#  username               :string(191)
#  created_at             :datetime
#  updated_at             :datetime
#  default_team_id        :integer          default(0)
#  domain_id              :integer          default(1)
#  inviter_id             :integer          default(0)
#
# Indexes
#
#  index_users_on_admin                    (admin)
#  index_users_on_authentication_token     (authentication_token)
#  index_users_on_confirmation_token       (confirmation_token) UNIQUE
#  index_users_on_current_sign_in_at       (current_sign_in_at)
#  index_users_on_current_sign_in_ip       (current_sign_in_ip)
#  index_users_on_email                    (email) UNIQUE
#  index_users_on_extern_uid_and_provider  (provider) UNIQUE
#  index_users_on_last_sign_in_ip          (last_sign_in_ip)
#  index_users_on_name                     (name)
#  index_users_on_reset_password_token     (reset_password_token) UNIQUE
#  index_users_on_unconfirmed_email        (unconfirmed_email)
#  index_users_on_username                 (username)
#

class User < ActiveRecord::Base
  include MultiEmail
  include CacheModel
  include PunditCan
  include ChangePathNumber
  include HasUserAccountConfirm

  acts_as_tagger
  include HasAvatar
  OUTSOURCED                   = 1
  team                      = 0
  SMS_LOGIN_TYPE               = 'sms'
  CAN_CREATE_GROUP_COUNT       = 10
  MAX_CHANGE_USERNMAE_NUMBER   = 5
  PASSWORD_INVALID             = -1
  NAMESPACE_IP_INVALID         = -2
  UPDATE_USERNMAE_SUCCESS      = 1
  CHANGE_USERNAME_EXCEED_LIMIT = -3
  FETCH_MAX_GPG_KEY_NUM        = 20

  INCLUDE_PLUS_USERNAME = 'gavin.kou+public'

  devise :database_authenticatable, :token_authenticatable, :lockable,
         :recoverable, :rememberable, :trackable, :validatable, :registerable, :confirmable, :timeoutable

  attr_accessor :force_random_password, :operated_action, :param_email, :skip_save_number, :skip_mailer

  # Virtual attribute for authenticating by either username or email
  attr_accessor :login, :access, :login_ip, :account, :login_type, :account_captcha, :verification_code

  # api

  enum :authentication_type, { not_limit: 1, hold_id_card: 2, alipay_face: 3 }
  has_one :namespace, -> { where('type IS NULL') }, foreign_key: :owner_id, class_name: 'Namespace'

  def namespace
    association_namespace = association(:namespace)
    unless association_namespace.loaded?
      # @see Namespace.find_by_owner_id_and_type_nil
      association_namespace.target = Namespace.find_by_owner_id_and_type_nil(self.id)
      association_namespace.set_inverse_instance(association_namespace.target) if association_namespace.target
    end
    super
  end

  has_one :user_info, dependent: :destroy
  has_many :members, dependent: :destroy
  has_many :team_members,
           class_name:  'TeamMember',
           foreign_key: 'user_id',
           dependent:   :destroy
  has_many :teams,
           through: :team_members,
           source:  :team
  has_many :namespaces, foreign_key: :owner_id
  # code
  has_many :codes, class_name: 'Code', dependent: :destroy, inverse_of: :user
  # remark
  has_many :user_remarks, dependent: :destroy
  # Profile
  has_many :keys, -> { where('"keys".type IS NULL') }, dependent: :destroy
  has_many :deploy_keys, -> { where("\"keys\".type = 'DeployKey'") }, dependent: :destroy
  has_many :gpg_keys, dependent: :destroy
  # namespaces
  has_many :associated_namespaces, through: :members, foreign_key: :team_id, class_name: 'Namespace', source: :namespace

  # Token
  has_many :user_token

  # Message
  has_many :received_messages, -> { where('user_id = to_user_id') }, class_name: 'UserMessage', foreign_key: :user_id, dependent: :delete_all
  has_many :user_messages, foreign_key: :to_user_id, dependent: :delete_all
  has_many :from_user_messages, class_name: 'UserMessage', foreign_key: :from_user_id, dependent: :delete_all
  has_many :message_sessions, dependent: :delete_all
  has_many :contact_sessions, class_name: 'MessageSession', foreign_key: :contact_id, dependent: :delete_all

  # Filters
  has_many :views, foreign_key: :creator_id, dependent: :destroy

  # Teams

  has_many :users_repos, dependent: :destroy
  has_many :tickets, dependent: :destroy, foreign_key: :author_id
  has_many :releases, dependent: :destroy, foreign_key: :author_id
  has_many :transfer_confirms, dependent: :destroy, foreign_key: :user_id
  has_many :notes, dependent: :destroy, foreign_key: :author_id
  has_many :pull_requests, dependent: :destroy, foreign_key: :author_id
  has_many :events, dependent: :delete_all, foreign_key: :author_id, class_name: 'Event'
  has_many :user_notifications, dependent: :delete_all
  has_many :user_notification_settings, dependent: :destroy
  has_many :assigned_tickets, foreign_key: :assignee_id, class_name: 'Ticket'

  has_many :created_repos, class_name: 'Repo', foreign_key: 'creator_id'
  has_many :forked_repos, -> { where('repos.parent_id > 0') }, class_name: 'Repo', foreign_key: 'creator_id'
  has_many :repos, through: :users_repos
  has_many :team_repos, -> { where('repos.team_id > 0') }, through: :users_repos, class_name: 'Repo'
  has_many :pinned_users_repos, dependent: :destroy
  has_many :pinned_repos, through: :pinned_users_repos, source: :repo
  has_many :stars, dependent: :destroy, class_name: 'Star', foreign_key: 'creator_id'
  has_many :own_repos, foreign_key: :creator_id, class_name: 'Repo'

  has_many :repo_label_refs
  has_many :repo_labels, through: :repo_label_refs

  has_many :followers_ref, as: :follow, class_name: 'Follow', dependent: :delete_all
  has_many :following_ref, dependent: :destroy, class_name: 'Follow', foreign_key: 'self_id', inverse_of: :self

  has_many :following, through: :following_ref, source: :follow, source_type: 'User'
  has_many :followers, through: :followers_ref, class_name: 'User', source: :self

  has_many :watches, dependent: :delete_all, class_name: 'Watch', foreign_key: 'self_id'
  has_many :reactions, dependent: :destroy
  has_many :attach_files, foreign_key: 'user_id', dependent: :destroy
  has_many :upload_assets # , dependent: :destroy
  has_many :login_logs, dependent: :delete_all

  has_many :app_shakes, foreign_key: 'user_id', dependent: :destroy
  has_many :oauth_applications, foreign_key: 'user_id', dependent: :destroy
  has_many :oauth_access_grants, foreign_key: 'resource_owner_id', dependent: :destroy
  has_many :oauth_access_tokens, foreign_key: 'resource_owner_id', dependent: :destroy
  has_many :businesses, foreign_key: 'user_id', dependent: :destroy

  has_many :contributions, foreign_key: 'user_id', dependent: :destroy
  has_many :emergencies, dependent: :delete_all
  #
  has_many :task_assignments, as: :assignmentable
  has_many :pull_requests_assign_to_self, through: :task_assignments, source: :targetable, source_type: 'PullRequest'
  has_many :assigned_pull_requests, -> { where("task_type = 'assign'") }, through: :task_assignments, source: :targetable, source_type: 'PullRequest'
  has_many :test_pull_requests, -> { where("task_type = 'test'") }, through: :task_assignments, source: :targetable, source_type: 'PullRequest'
  has_many :pull_request_assigns, dependent: :destroy
  has_many :coin_Logs, dependent: :destroy #
  has_many :wiki_infos, foreign_key: 'creator_id', dependent: :destroy
  has_many :ticket_collaborators, dependent: :delete_all
  has_many :collaborative_tickets, through: :ticket_collaborators, source: :ticket

  has_many :user_statistics, dependent: :delete_all
  has_many :invited_applications, foreign_key: :inviter_id, class_name: 'MemberApplication',  dependent: :delete_all
  has_many :be_invited_applications, foreign_key: :applicant_id, class_name: 'MemberApplication',  dependent: :delete_all
  has_many :team_infos, foreign_key: :inviter_id

  has_many :project_user_refs, dependent: :destroy
  has_many :projects, through: :project_user_refs
  has_many :search_templates, foreign_key: :user_id, class_name: 'SearchTemplate', dependent: :destroy
  has_many :stared_repos, through: :stars, foreign_key: :repo_id, source: :repo
  has_many :watched_repos, through: :watches, foreign_key: :repo_id, source: :repo
  has_many :own_public_repos, -> { where('repos.visibility = 1') }, foreign_key: :creator_id, class_name: 'Repo'
  has_many :own_private_repos, -> { where('repos.visibility = 0') }, foreign_key: :creator_id, class_name: 'Repo'

  has_many :project_collections, dependent: :delete_all
  has_many :credentials, as: :target, dependent: :destroy
  has_many :project_access_infos, dependent: :delete_all
  has_many :member_intros, dependent: :delete_all
  has_many :import_records, foreign_key: :operator_id, class_name: 'ImportRecord', dependent: :delete_all

  # Validations
  before_validation do
    self.name &&= self.name.strip
  end
  validates :name, presence: true,
            length: { maximum: 60 },
            format: { with: Gitskiff::Regex.user_name_regex },
            if: -> { new_record? || name_changed? }
  validates :repos_limit, presence: true, numericality: { greater_than_or_equal_to: 0 }

  validates :username, presence: true, uniqueness: { case_sensitive: false }, allow_nil: false,
            exclusion: { in: Gitskiff::PathRegex::TOP_LEVEL_ROUTES },
            length: { within: 2..35 },
            format: { with: Gitskiff::Regex.username_regex, message: :format },
            if: -> { username_changed? && !skip_save_number }

  validates :notification_level, presence: true

  validates :public_info, presence: true
  validate :namespace_uniq, if: :username_changed?
  validate :email_valid, on: :create

  before_validation :generate_password,           on: :create
  before_save       :on_user_before_save
  before_create     :on_user_before_create
  after_save        :on_user_after_save
  after_update      :on_user_after_update
  after_destroy     :on_user_after_destroy
  after_commit      :on_user_commit
  before_save       :ensure_authentication_token
  after_commit      :save_change_username_number, on: :update, if: -> { previous_changes.include?('username') && !skip_save_number }
  after_commit      :save_sign_up_ip,             on: :create
  alias_attribute   :private_token, :authentication_token

  delegate :path, to: :namespace, allow_nil: true, prefix: true
  delegate :team, :formatted_oauth_scopes, :role_type, :sign_up_ip, :sign_up_area,
           to: :user_info, allow_nil: true
  alias_method :personal_oauth_scopes, :formatted_oauth_scopes

  include AASM

  aasm column: :state, whiny_transitions: false do
    state :active, initial: true
    state :blocked
    state :removed

    event :block, after: :after_block do
      transitions from: :active, to: :blocked
    end

    event :activate do
      transitions from: :blocked, to: :active
    end

    event :remove, after: :after_remove do
      transitions from: :any, to: :removed
    end
  end

  # Scopes
  scope :admins, -> { where('role >= ?', 1) }
  scope :blocked, -> { where(state: 'blocked') }
  scope :active, -> { where(state: 'active') }
  scope :alphabetically, -> { order('name ASC') }
  scope :in_team, ->(team) { where(id: team.member_ids) }
  scope :not_in_team, ->(team) { where('users.id NOT IN (:ids)', ids: team.member_ids) }
  scope :without_repos, -> { where('id NOT IN (SELECT DISTINCT(user_id) FROM users_repos)') }
  scope :unconfirm, -> { where(confirmed_at: nil) }

  scope :alive, -> { where(state: %w[active blocked]) }
  # default_scope { where(team_id: 0) }
  #
  # Class methods
  #

  def as_json(options = nil)
    super(options).except('authentication_token', 'oauth2_token', 'admin')
  end

  class << self
    def dropdown_filter(project_id = nil)
      users = where(id: ProjectUserRef.where(project_id:).pluck(:user_id)) if project_id.present?
      (users || self).order('"users".id ASC')
    end

    # Email-only authentication
    def find_for_database_authentication(warden_conditions)
      login = (warden_conditions[:email] || warden_conditions[:login]).to_s.strip.downcase
      find_by(email: login) || find_by(username: login)
    end

    def filter(filter_name)
      case filter_name
      when 'admins'
          self.admins
      when 'blocked'
          self.blocked
      when 'wop'
          self.without_repos
      when 'unconfirm'
          self.unconfirm
      when 'multi-email'
          self.where(id: Email.group(:user_id).having('count(user_id) > 1').pluck(:user_id))
      when 'active'
          self.active
      else
          self.where(nil)
      end
    end

    def team_search(team, query)
      joins(:team_members).where(members: { team_id: team.id })
        .where('"users".name LIKE :q or "users".username LIKE :q or "users".email LIKE :q or "members".remark LIKE :q',
                q: "%#{query}%")
    end

    def team_search_by_query(query)
      where('"users".name LIKE :q or "users".username LIKE :q or "users".email LIKE :q or "members".remark LIKE :q', q: "%#{query}%")
    end

    def format_username(username, path = nil)
      return if username.blank?
      username_of_path = path.present? ? "#{path}_#{username}" : username

      username = username_of_path if username_of_path.size <= 35

      if username.first.is_a?(Integer)
        prefix   = [ *'a'..'z', *'A'..'Z' ].sample(5).join
        username = "#{prefix}_#{username}"
      end
      username = username[0..34]
      username.gsub(/[^a-zA-Z0-9_\-.]/, '_')
    end

    def bind_by?(pro, acc)
      find_by_oauth(pro, acc).present?
    end

    # @return {Hash}  e.g: { id/username/query_email => user }
    def where_group_email(emails)
      return {}.freeze if emails.blank?

      all_virtual_domains = [ Email::VIRTUAL ] + Email::VIRTUAL_LEGACY
      user_ids, user_usernames, real_emails = [], [], []
      emails.each do |email|
        email = email.to_s
        next if email.end_with?('@users.noreply.github.com')
        virtual_domain = all_virtual_domains.find { |d| email.end_with?(d) }
        real_emails << email && next unless virtual_domain
        identity = email.split(virtual_domain).first
        user_usernames << identity && next if identity == INCLUDE_PLUS_USERNAME
        identity.include?('+') ? user_ids << identity.split('+').first : user_usernames << identity
      end

      users = select([ :id, :username, :email ]).active
      users_by_ids = user_ids.present? ? users.where(id: user_ids) : []
      users_by_usernames = user_usernames.present? ? users.where(username: user_usernames) : []
      users_by_emails = []
      if real_emails.present?
        real_emails.in_groups_of(100, false) do |batch_eamil|
          users_by_emails += joins(:emails).active.select('users.id, users.username, emails.email AS email').where(emails: { email: batch_eamil })
        end
      end

      users_hash = (users_by_ids + users_by_usernames + users_by_emails).uniq(&:email).each_with_object({}) do |user, hash|
        hash[user.email.downcase] = user
        hash[user.username.downcase] = user
        hash[user.id.to_s] = user
      end

      users_hash.define_singleton_method :find_user do |email|
        virtual_domain = ([ Email::VIRTUAL ] + Email::VIRTUAL_LEGACY).find { |d| email.end_with?(d) }
        unless virtual_domain
          users_hash[email]
        else
          identity = email.split(virtual_domain).first
          if identity != INCLUDE_PLUS_USERNAME && identity.include?('+')
            users_hash[identity.split('+').first]
          else
            users_hash[identity]
          end
        end
      end

      users_hash.freeze
    end

    def find_by_id(id)
      find_by(id: id.to_i)
    end

    def find_by_email(email)
      return nil if email.blank?
      email = email.to_s

      return Email.find_active_by_email(email).try(:user) unless email.end_with?(Email::VIRTUAL)

      identity = email.split(Email::VIRTUAL).first
      return find_by(username: identity) if identity == INCLUDE_PLUS_USERNAME
      identity.include?('+') ? find_by(id: identity.split('+').first) : find_by(username: identity)
    end

    # find user by space path, if not found, will find user that mapped by the username in history path
    def find_by_username(username)
      user = find_by(username:)
      return user if user.present?

      reloaded_name = ResourcePathHistories::NamespacePathHistory.get_current_path_by_history(username)
      username = reloaded_name if reloaded_name.present?
      find_by(username:)
    end

    # only find user by real username(space path)
    def find_user_by_real_username(username)
      find_by(username:)
    end

    def exist_username?(username)
      find_by(username:).present?
    end

    def find_by_username_or_name(identifier, team = nil)
      user = User.find_by_username(identifier)
      user ||= team.all_users.find_by(members: { remark: identifier }) if team.is_a?(Team)
      user ||= team.all_users.find_by(name: identifier) if team.is_a?(Team)
      user ||= User.find_by_name(identifier)
      user
    end
  end

  def namespace_without_cache
    @namespace_without_cache ||= Namespace.find_by_owner_id_and_type(self.id, nil)
  end

  def bio
    user_info&.bio
  end

  def gl_id
    "user-#{id}"
  end

  def namespace_repos
    namespace.repos
  end

  def reload_namespace
    @namespace = nil
    @namespace_without_cache = nil
  end

  #
  # Instance methods
  #
  def to_param
    username
  end

  def generate_password
    if self.force_random_password
      self.password = self.password_confirmation = Devise.friendly_token.first(8)
    end
  end

  # Repos user has access to
  def authorized_repos
    self.repos.order('public ASC, parent_id ASC')
  end


  ADMINS = {
    OPERATOR_ADMIN: 0x1,
    TEAM_ADMIN: 0x2,
    DATA_ADMIN: 0x4,
    SYS_ADMIN: 0x8,
    IP_MANAGE_ADMIN: 0x10,
    CUSTOMER_SUPPORT_ADMIN: 0x100,
    SALE_ADMIN: 0x1000,
    PREMIUM_ADMIN: 0x2000,
    SUPER_ADMIN: 0xFFFF
  }

  PUBLIC_INFO = {
    EMAIL: 0x1,
    SERVICE_MENU: 0x20,
    ALL_SHOW: 0x7F,
    KEEP_EMAIL_PRIVATE: 0x100,
    BROKEN_PUSH_EXPOSE_EMAIL: 0x200,
    PROFESSION: 0x800,
    LINKEDIN: 0x4000,
    SYNC_REPO: 0x8000,
    GIT_MODAL: 0x10000,
    SEX: 0x20000
  }

  def is_admin?
    super_admin?
  end

  def group_admin?(group)
    false
  end

  def admin_role?
    role > 0
  end

  # operator_admin?, team_admin?, data_admin?, sys_admin?, super_admin?
  # customer_support_admin?, sale_admin?
  ADMINS.each do |key, value|
    define_method "#{key.to_s.downcase}?" do
      check_role(value)
    end
  end

  def check_role(value)
    role & value == value
  end

  PUBLIC_INFO.each do |key, value|
    define_method "show_#{key.to_s.downcase}?" do
      check_show_public_info(value)
    end

    define_method "change_#{key.to_s.downcase}" do |bool|
      self.public_info = bool ? public_info | PUBLIC_INFO[key] : public_info ^ PUBLIC_INFO[key]
    end

    define_method "change_#{key.to_s.downcase}!" do |bool|
      return true if self.send("show_#{key.to_s.downcase}?") === bool
      bool ? update_attribute(:public_info, public_info | PUBLIC_INFO[key]) :
          update_attribute(:public_info, public_info ^ PUBLIC_INFO[key])
    end
  end

  def check_show_public_info(value)
    public_info & value == value
  end

  def require_ssh_key?
    keys.count == 0
  end

  def can_change_username?
    is_admin?
  end

  def can_create_repo?
    repos_limit > own_repos.count
  end

  def can_create_private_repo?
    private_count - private_repos.count > 0
  end

  def private_repos
    own_repos.where(visibility: 'private')
  end

  def own_repos_blank?
    own_repos.where(team_id: 0).count == 0
  end

  def can_select_namespace?
    several_namespaces? || is_admin?
  end

  def can?(action, subject)
    super(self, action, subject)
  end

  def pundit?(action, team)
    return true if is_admin?

    member = team_member(team)
    return false if member.blank?
    team_role = member.team_role
    if action.to_s.start_with?('global_')
      team_role.send("#{action}?")
    else
      if team_role.respond_to?("global_#{action}?") && team_role.send("global_#{action}?")
        return true
      end
      team_role.send("#{action}?")
    end
  end

  def first_name
    name.split.first unless name.blank?
  end

  def cared_pull_requests
    PullRequest.cared(self)
  end

  def can_change_pr_target_branch?(pull_request)
    !pull_request.merged? && can?(:modify_pull_request, pull_request)
  end

  def can_change_pr_assigner?(pull_request)
    (pull_request.default_none_reviewer? || can?(:modify_pull_request, pull_request.repo)) && !pull_request.merged?
  end

  def can_change_pr_tester?(pull_request)
    (pull_request.default_none_tester? || can?(:modify_pull_request, pull_request.repo)) && !pull_request.merged?
  end

  def can_change_pr_api_reviewer?(pull_request)
    (pull_request.default_none_api_reviewer? || can?(:modify_pull_request, pull_request.repo)) && !pull_request.merged?
  end

  def can_change_pr_assigner_for_new?(repo, branch)
    @can_change_pr_assigner_for_new ||= repo.default_assigns(branch).assigners.count.zero?
  end

  def can_change_pr_tester_for_new?(repo, branch)
    @can_change_pr_tester_for_new ||= repo.default_assigns(branch).testers.count.zero?
  end

  def can_change_pr_api_reviewer_for_new?(repo, branch)
    @can_change_pr_api_reviewer_for_new ||= repo.default_assigns(branch).api_reviewers.count.zero?
  end

  def repos_limit_left
    repos_limit - own_repos.count
  end

  def repos_limit_percent
    return 100 if repos_limit.zero?
    (own_repos.count.to_f / repos_limit) * 100
  end

  def private_repo_percent
    return 100 if private_count.zero?
    (private_repos.count.to_f / private_count) * 100
  end

  LAST_PUSH_EVENT_KEY = 'LAST_PUSH_EVENT_CACHE_KEY'.freeze

  def last_push_event_key
    "#{LAST_PUSH_EVENT_KEY}_#{id}"
  end

  def recent_push
    event_id = Rails.cache.read(last_push_event_key)
    Event.find_by_id(event_id.to_i) if event_id.present?
  rescue
    nil
  end

  def set_recent_push(event_id)
    Rails.cache.write(last_push_event_key, event_id.to_s, expires_in: 1.hour) if event_id.present?
  end

  def delete_last_push_event_cache
    Rails.cache.delete(last_push_event_key) if Rails.cache.exist?(last_push_event_key)
  end

  def several_namespaces?
    namespaces.many?
  end

  def namespace_id
    namespace.try :id
  end

  def all_admin_repos
    @all_admin_repos ||= begin
                        team_ids = self.team_members.includes(:team_role).map { |member| member.team if member.team_role.global_setting_repo? }
                        repo_ids = users_repos.where('repo_access >= ?', UsersRepo::DEVELOPER).pluck(:repo_id)
                        repo_ids << Repo.where(team_id: team_ids).pluck('repos.id')
                        Repo.where(id: repo_ids.flatten.uniq)
                      end
  end

  def admin_teams
    team_ids = self.team_members.includes(:team_role).map do |member|
      member.team.id if member.team_role.global_admin_team?
    end
    Team.where(id: team_ids)
  end

  def admin_team_repo_ids(team)
    @admin_team_repo_ids ||= {}
    key = "admin_team_repo_ids:#{team.id}:#{id}"
    @admin_team_repo_ids[key] ||= begin
      if can?(:global_setting_repo, team)
        team.repo_ids_with_cache
      else
        can_access_repo_ids = team.repos_by_user(self).pluck(:id)
        repo_ids = repos.in_team(team).where("\"users_repos\".repo_access >= #{UsersRepo::MASTER}").pluck(:id)
        repo_ids &= can_access_repo_ids
        repo_ids.uniq
      end
    end
  end

  def teams_count_with_cache
    TeamMember.teams_count_with_cache(self)
  end

  def teams_with_cache
    TeamMember.teams_with_cache(self)
  end

  def stared_codes
    Code.joins(:stars).where('stars.creator_id = ? AND stars.code_id IS NOT NULL', self.id)
  end

  def stared_repo?(repo)
    @stared_repo = ActiveRecord::Base.connection.execute("SELECT \"stars\".\"id\" FROM \"stars\" WHERE (creator_id=#{id} AND repo_id=#{repo.id}) LIMIT 1")
    @stared_repo.entries.first.present? rescue false
  end

  def name_with_username
    "#{name} (#{username})"
  end

  def tm_of(repo)
    repo.team_member_by_id(self.id)
  end

  def manage_deploy_key?(key)
    return false if key.blank? || key.system?
    id == key.user_id || can?(:setting, key.first_repo)
  end

  def follow(object)
    follow = following_ref.find_or_initialize_by(follow: object)
    return follow if follow.persisted?
    follow.save
    follow
  end

  def unfollow(object)
    following_ref.find_by_follow_id_and_follow_type(object.id, object.class.base_class.name).try(:destroy)
  end

  def follow?(object)
    following_ref.exists?(follow_id: object, follow_type: object.class.base_class.name)
  end

  def get_following_ref_by_objects(objects)
    following_ref.where(follow_id: objects)
  end

  def watched_repo?(repo)
    @watched_repo = ActiveRecord::Base.connection.execute("SELECT \"watches\".\"id\" FROM \"watches\" WHERE (self_id=#{id} AND repo_id=#{repo.id}) LIMIT 1")
    @watched_repo.entries.first.present? rescue false
  end

  def repo_watch(repo)
    return if repo.blank?
    Watch.find_by(self_id: self.id, repo_id: repo.id)
  end

  def repo_star(repo)
    return if repo.blank?
    Star.where(creator_id: self.id, repo_id: repo.id).first
  end

  def update_avatar_from_url(url)
    return nil unless url =~ /^https?:\/\//i
    update_column(:avatar, url)
  rescue => ex
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}"
    nil
  end

  def to_hash
    right_name  = if !name.is_crud_empty?
                    name
                  elsif !username.is_crud_empty?
                    username
                  else
                    email
                  end

    {
      id:,
      email: is_keep_email_private? || is_virtual_email? ? virtual_email : (committed_email.email rescue virtual_email),
      name: right_name,
      user: username,
      url: web_url,
      time: Time.now
    }
  end

  def update_with_password_with_osc(params, *options)
    current_password = params.delete(:current_password)

    if params[:password].blank?
      params.delete(:password)
      params.delete(:password_confirmation) if params[:password_confirmation].blank?
    end
    passwd_hash = { password: params[:password], password_confirmation: params[:password_confirmation] }
    result = if valid_password?(current_password) && passwd_hash[:password].present? && current_password != passwd_hash[:password]
               update(passwd_hash)
             else
               self.assign_attributes(passwd_hash)
               self.valid?
               if current_password == passwd_hash[:password]
                 self.errors.add(:current_password, :repeated)
               else
                 self.errors.add(:current_password, current_password.blank? ? :blank : :invalid)
               end
               false
             end

    clean_up_passwords
    result
  end

  def force_change_password(params)
    passwd_hash = {
      password: params[:password],
      password_confirmation: params[:password_confirmation],
      need_change_password: false
    }
    update(passwd_hash)
    clean_up_passwords
  end

  def valid_password?(pwd, team_check = false, from = nil)
    return super(pwd) unless in_team?
    ::Teams::Admin::SecurityService.check_forbidden(self)
    validate_result = super(pwd)
    if team_check && @already_check.blank?
      TeamWorker.perform_async('check_warning', id, login_ip, validate_result, from)
      @already_check = true
    end
    validate_result
  end

  def inviter
    ::User.find(self.inviter_id) unless self.inviter_id == 0
  end

  def invited
    ::User.where(inviter_id: id)
  end

  def block?
    blocked?
  end

  def is_team_viewer?(team)
    return false if team.blank?
    !!team.viewer_members.find_by_user_id(self.id)
  end

  def reset_forced_out
    self.update_attribute(:forced_out, false)
  end

  def remote_fetch_queue_key
    @remote_fetch_queue_key ||= "remote_fetch_queue_#{id}_#{Time.now.to_s(:date_consec)}"
  end

  def local_fetch_queue_key
    @local_fetch_queue_key ||= "local_fetch_queue_#{id}_#{Time.now.to_s(:date_consec)}"
  end

  def remote_fetch_queue
    @remote_fetch_queue ||= Rails.cache.get(remote_fetch_queue_key).to_i || 0
  end

  def local_fetch_queue
    @local_fetch_queue ||= Rails.cache.get(local_fetch_queue_key).to_i || 0
  end

  def inc_remote_fetch_queue
    Rails.cache.incr(remote_fetch_queue_key)
  end

  def dec_remote_fetch_queue
    Rails.cache.decr(remote_fetch_queue_key)>0 || Rails.cache.delete_multi(Array(remote_fetch_queue_key))
  end

  def inc_local_fetch_queue
    Rails.cache.incr(local_fetch_queue_key)
  end

  def dec_local_fetch_queue
    Rails.cache.decr(local_fetch_queue_key)>0 || Rails.cache.delete_multi(Array(local_fetch_queue_key))
  end

  def send_confirmation_instructions
    unless self.unconfirmed_email.nil?
      @reconfirmation_required = false

      unless @raw_confirmation_token
        generate_confirmation_token!
      end

      opts = send_confirmation_instructions_opts
      send_devise_notification(:confirmation_instructions, @raw_confirmation_token, opts)
    else
      super
    end
  end

  def send_pwd_overdue_instructions
    opts = send_pwd_overdue_instructions_opts
    send_devise_notification(:pwd_overdue_instructions, opts)
  end

  def confirmation_required?
    super
  end

  def get_access(subject)
    @access ||= Hash.new
    key = "#{subject.class.name}:#{subject.id}:#{id}"
    return @access[key] if @access.has_key?(key)

    access = case subject.class.name
             when 'Repo'
                 subject.member(id)&.repo_access || subject.group_auth_by_member(self)&.access_level
             when 'Team'
                 Gitskiff::AppLogger.info 'Wrong call, Team is no longer use access_level!'
                 nil
             end
    @access[key] = access.to_i
  end

  def owned_team
    @owned_team ||= Team.find_by_owner_id(self.id)
  end

  def self.find_by_inviter(invite)
    find_by_username(invite)
  end

  def contributions_hash(now_time = Time.now)
    @contributions_hash ||= begin
      user_contributions = {}
      begin_time = now_time - 1.year

      begin_date = begin_time
      while begin_date <= now_time
        date_key = begin_date.to_s(:date_consec)
        user_contributions[date_key] = 0
        begin_date += 1.day
      end

      contributions = self.contributions.between_times_with_date_time(begin_time.beginning_of_day, now_time.end_of_day).select('date_time, count')
      contributions.each do |c|
        date = c.date_time&.to_time&.to_s(:date_consec)
        user_contributions[date] = c.count if user_contributions[date]
      end
      user_contributions
    end
  end

  def team
    teams.first
  end

  def in_team?
    return @_in_team if defined?(@_in_team)
    @_in_team = (teams_count_with_cache > 0)
  end

  def in_the_team?(team)
    team = Team.find_by(path: team) if team.is_a?(String)
    return false unless team.is_a?(Team)
    !!team_member(team)
  end

  def team_member(team)
    @team_member ||= {}
    key = "team_member:#{team.id}:#{id}"
    return @team_member[key] if @team_member[key].present?
    @team_member[key] ||= team.member(id)
  end

  def team_role(team)
    team_member(team).try(:team_role)
  end

  def is_team_member_history?(team_id)
    history_user_ids = TeamMemberHistory.user_ids_with_cache(team_id)
    history_user_ids.include?(id)
  rescue
    false
  end

  def team_occupation(team)
    team_member(team).try(:occupation)
  end

  def team_member_remark(team = nil)
    return name unless team.is_a?(Team)
    team_member(team).try(:remark).presence || name
  end

  def pull_counts
    stat_types = [ AccessLog::SSH_PULL, AccessLog::HTTP_PULL ]
    AccessLogAdaptService.user_access_log_count(
      {
        user_ids: [ self.id ],
        stat_types:,
        earliest_created_at: self.created_at.to_i
      }
    ) do
      self.access_logs.where(stat_type: stat_types).count
    end
  end

  def push_counts
    stat_types = [ AccessLog::SSH_PUSH, AccessLog::HTTP_PUSH ]
    AccessLogAdaptService.user_access_log_count(
      {
        user_ids: [ self.id ],
        stat_types:,
        earliest_created_at: self.created_at.to_i
      }
    ) do
      self.access_logs.where(stat_type: stat_types).count
    end
  end

  def contribution_counts
    now_time = Time.now
    begin_time = now_time - 1.month
    counts = 0
    contributions = self.contributions.between_times_with_date(begin_time, now_time.end_of_day)
    contributions.each do |c|
      count = c.contribution.scan(/,/).size
      counts += count
    end
    counts
  end

  def information
    @information ||= UserInfo.find_or_create_by(user_id: id)
  end

  def oauth_scopes_limited?
    information.oauth_scopes.present?
  end

  def charged?
    false
  end

  def reliable?
    false
  end

  def is_team_creator?(team)
    self.id == team.owner_id
  end

  def timeout_in
    @timeout_in ||= 1.year
  end

  def timeout_in=(time)
    @timeout_in = time
  end

  def web_url
    "#{Gitskiff.config.gitskiff.url}/#{username}"
  end

  def get_notice_setting(target_type, action)
    @noti_settings ||= UserNotificationSetting.settings_with_cache(self)

    setting = @noti_settings.find do |setting|
      setting.target_type == target_type.to_s && setting.action == action.to_s
    end

    return setting if setting

    way_of_notice = UserNotificationSetting::DEFAULT_SETTINGS[target_type][action] rescue 0
    UserNotificationSetting.new(way_of_notice:)
  end

  # @methods web_notice? email_notice?
  UserNotificationSetting::NOTICE_WAYS.keys.each do |notice_way|
    define_method "#{notice_way}_notice?" do |setting_key|
      return if setting_key.blank?

      target_type, action = setting_key.split('#')
      notice_setting = get_notice_setting(target_type, action)

      notice_setting.public_send("#{notice_way}?")
    end
  end

  UserNotificationSetting::MESSAGE_TYPES.keys.each do |msg_type|
    define_method "msg_for_#{msg_type}?" do
      notice_setting = get_notice_setting('user', 'msg')
      notice_setting.public_send("#{msg_type}?")
    end
  end

  def enabled_user_msg?
    return true if msg_for_all?
    current_user = Gitskiff::SafeRequestStore.store[:current_user]
    return false unless current_user.present?
    allow_ids = if msg_for_followers? && msg_for_following?
                  (followers_ref.pluck(:self_id) + following_ref.user_type.pluck(:follow_id)).uniq
                elsif msg_for_followers?
                  followers_ref.pluck(:self_id)
                elsif msg_for_following?
                  following_ref.user_type.pluck(:follow_id).uniq
                end
    allow_ids.to_a.include?(current_user.id)
  end

  def already_applied?(destination)
    !!destination.member_applications.find_by_applicant_id_and_state(self.id, 'pending')
  end

  def can_download_code?(url)
    imported_path_with_namespace = url.gsub(Gitskiff::Regex.hosts_regx, '').gsub(/(\.git|\/)$/, '')
    imported_repo = Repo.find_with_namespace(imported_path_with_namespace)
    imported_repo.present? && can?(:download_code, imported_repo)
  end

  def send_signup_email_captcha(opts = {})
    send_devise_notification(:signup_email_captcha_instructions, opts)
  end

  def send_cancellation_email_captcha(opts = {})
    send_devise_notification(:cancellation_email_captcha_instructions, opts)
  end

  def cancellation_notify(opts = {})
    send_devise_notification(:cancellation_notify, opts)
  end

  def limited?
    created_at > 3.months.ago
  end


  def login_ip_first
    @login_ip_first ||= login_ip.split(',').first if login_ip.present?
  end

  def last_sign_in_ip_first
    last_sign_in_ip.present? ? last_sign_in_ip.split(',').first : ''
  end

  def frequently_ip?(ip = login_ip_first)
    return true if IpAnalysis.lan_ip?(ip)
    return true if current_sign_in_ip.include?(ip) || last_sign_in_ip.include?(ip)
    return true if [ ip, current_sign_in_ip, last_sign_in_ip ].index(&:blank?)
    login_province = SM.find_by_ip(ip)[:province]
    current_province = SM.find_by_ip(current_sign_in_ip.to_s.split(',').first)[:province]
    last_province = SM.find_by_ip(last_sign_in_ip.to_s.split(',').first)[:province]
    login_province == current_province || login_province == last_province
  rescue => e
    Gitskiff::AppLogger.error("#{self.class.name}.#{__method__} #{e.message}")
    true
  end

  def all_emails
    emails.map(&:email).append(email)
  end

  def verified_email?(check_email)
    downcased = check_email.downcase
    return confirmed? if email.downcase == downcased

    !!(emails.find_by_email(downcased).try(:confirmed?))
  end

  def update_invalid_gpg_signatures
    gpg_keys.each(&:update_invalid_gpg_signatures)
  end

  def set_login_ip(ip)
    self.login_ip = ip
    update_current_sign_in_at
  end

  def update_current_sign_in_at
    if current_sign_in_at.to_i < Time.now.beginning_of_day.to_i
      update_column(:current_sign_in_at, Time.now)
    end
  end

  # input
  # output
  def remark_by(user)
    return unless user
    user.user_remarks_with_cache.detect { |u| u.target_id == id && u.user_id == user.id }
  end

  # input
  # output
  def has_remark_by?(user)
    remark_by(user).try(:name).present?
  end

  # get user remark name or name
  def user_nickname(user)
    user.remark_by(self).try(:name).presence || user.name
  end

  def nickname(user, team = nil)
    return self.display_name unless user.is_a?(User)

    if team.is_a?(Team)
      if team.member(user).present?
        team_member = team.member(self)
        return team_member.remark if team_member.try(:remark).present?
      end
    end

    user_remark = user.user_remarks_with_cache.find { |user_remark| user_remark.target_id == self.id }
    return user_remark.name if user_remark.try(:name).present?

    self.display_name
  end

  def self.user_devise_authenticate(user, params, request, opts = {}, &block)
    return [ false, 'not_found_in_database' ] unless user
    from_to = opts.delete(:from_to) || 'login'
    scope = opts.delete(:scope) || 'user'
    verify_opts = opts.delete(:verify_opts) || {}
    remote_data = get_remote_data(request)
    login_ip = remote_data[:gitskiff_remote_addr]
    user.login_ip = login_ip
    user.login_type ||= params[scope]['login_type']

    if user.failed_attempts.to_i > 2 && request.env['devise.captcha_validate_result'] != 'succeed'
      [ false, request.env['devise.captcha_validate_result'] ]
    elsif block_given? ? block.call : user.valid_password?(params[scope]['password'])
      [ true, '1' ]
    else
      login = params[scope][:login] || params[scope][:email] || params[:username] || params[:email] rescue nil
      LoginLog.create_or_upadte_login_log(user, remote_data, login:, state: LoginLog::FAIL_STATUS, error_action: 'password_error')
      user.failed_attempts.to_i > 2 ? [ false, 'not_found_and_show_captcha' ] : [ false, 'not_found_in_database' ]
    end
  end

  def keep_emails_private(flag = true)
    if flag
      update_attribute(:public_info, public_info | PUBLIC_INFO[:KEEP_EMAIL_PRIVATE] | PUBLIC_INFO[:BROKEN_PUSH_EXPOSE_EMAIL])
    else
      update_attribute(:public_info, public_info & ~PUBLIC_INFO[:KEEP_EMAIL_PRIVATE] & ~PUBLIC_INFO[:BROKEN_PUSH_EXPOSE_EMAIL])
    end
  end

  def pseudo_email
    "#{id}+#{username}#{Email::VIRTUAL}"
  end

  def broken_commit_email
    commit_email = emails.where("emails.confirmed_at IS NOT NULL AND emails.scope & #{PUBLIC_INFO[:BLOG]} !=0")
    commit_email.blank? ? pseudo_email : commit_email.first.email
  end

  def signed_off_by_info
    name = display_name || display_username
    "Signed-off-by: #{name} <#{default_commit_email_address}>"
  end

  def default_commit_email_address
    return virtual_email if is_keep_email_private? || emails.whole.blank?

    committed_email&.email
  end

  def keep_email_private_enabled?
    (public_info & PUBLIC_INFO[:KEEP_EMAIL_PRIVATE]) != 0
  end

  def broken_expose_email_enabled?
    (public_info & PUBLIC_INFO[:BROKEN_PUSH_EXPOSE_EMAIL]) != 0
  end

  def broken_push_expose_email(flag = true)
    if flag
      update_attribute(:public_info, public_info | PUBLIC_INFO[:BROKEN_PUSH_EXPOSE_EMAIL])
    else
      update_attribute(:public_info, public_info & ~PUBLIC_INFO[:BROKEN_PUSH_EXPOSE_EMAIL])
    end
  end

  def create_or_update_user_info(args)
    return unless args.present?
    if user = UserInfo.find_by_user_id(id)
      user.update(args)
    else
      data = args.merge!(user_id: id)
      create_user_info(data)
    end
  end

  # User manager gpg whitelist with id is 1
  def manager_gpg_whitelist?
    id == Settings.gitskiff['gpg_whitelist_administrator_id']
  end

  # FIXME update devise
  # lib/devise/models/recoverable.rb#send_reset_password_instructions
  def generate_reset_password_token!
    raw, enc = Devise.token_generator.generate(self.class, :reset_password_token)
    self.reset_password_token   = enc
    self.reset_password_sent_at = Time.now.utc
    self.save(validate: false)
    raw
  end

  def star_repo(repo)
    star = repo.user_star(self)
    star_count = repo.stars_count
    return star_count if star.present?

    star = repo.stars.new
    star.creator = self
    return star_count unless star.save

    star_count += 1

    return star_count if repo.visibility_private?

    star_count
  end

  def watch_repo(repo, watch_type)
    return 0 unless repo

    watch       = repo.user_watch(self)
    watch_count = repo.watches_count

    if watch
      watch.update(watch_type:)
      return watch_count
    end

    watch        = watches.new(watch_type:, repo_id: repo.id)
    watch_count += 1 if watch.save
    watch_count
  end

  def unwatch_repo(repo)
    return 0 unless repo

    watch        = repo.user_watch(self)
    watch_count  = repo.watches_count
    return watch_count unless watch

    watch_count -= 1 if watch.destroy
    watch_count
  end

  def user_remarks_with_cache
    @user_remarks_with_cache ||= UserRemark.user_remarks_with_cache(self)
  end

  def projects
    project_ids = project_user_refs.pluck(:project_id)
    Project.where(id: project_ids.uniq)
  end

  def gpg_cache_key
    CacheKey.user_gpg_keys_cache_key(id)
  end

  def fetch_valid_gpg_keys
    Rails.cache.fetch(gpg_cache_key, expires_in: 1.minutes) do
      gpg_keys.limit(FETCH_MAX_GPG_KEY_NUM).select(&:verified?).map(&:key).join("\n")
    end
  end

  def team_and_groups
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.user_team_groups(id), Namespace) do
      member_ids = Member.where(user_id: id).pluck(:team_id).uniq
      Namespace.where(id: member_ids, type: 'Team').pluck(:id)
    end
  end

  def has_active_email?
    emails.present?
  end

  def reset_password_default
    passwd_hash = {
      password: Settings.gitskiff.default_password,
      password_confirmation: Settings.gitskiff.default_password,
      need_change_password: is_database? && true
    }

    update!(passwd_hash)
  end

  private

  def after_block
    codes.update_all(in_square: false)
  end

  def after_remove
    if team
      errors.add(:base, 'This user has unexited team or owns a team and cannot be deleted.')
      raise ActiveRecord::Rollback
    end

    # aasm does not pass a transition object; capture the previous state before transitioning
    previous_state = aasm.from_state.to_s
    DestroyUserWorker.perform_in(1.second, id, previous_state)
  end

  def send_confirmation_instructions_opts
    {
      to: unconfirmed_email,
      subject: 'Gitskiff - Email address change confirmation',
      template_name: 'reconfirmation_instructions'
    }
  end

  def send_pwd_overdue_instructions_opts
    { to: email, subject: 'Gitskiff - Password change reminder', template_name: 'pwd_overdue_instructions' }
  end

    # custom validate
    def namespace_uniq
      namespace_name = self.username
      if Namespace.exist_path?(namespace_name)
        self.errors.add :username, 'already exist'
      end
    end

    def email_valid
      errors.add(:email, 'Email has already been registered') if ::Email.find_active_by_email(email).present?
    end

    def save_sign_up_ip
      current_ip = Gitskiff::SafeRequestStore.store[:request]&.headers.try(:[], 'X-Forwarded-For')
      unless current_ip.present?
        return Gitskiff::AppLogger.info "user_#{self.id} save_sign_up_ip failed"
      end
      current_ip = current_ip.split(',').first
      resource_info = { sign_up_ip: current_ip }
      resource_info[:sign_up_area] = SM.find_by_ip(resource_info[:sign_up_ip]).values.join('-')
      self.create_or_update_user_info(resource_info)
    end

  # Callbacks migrated from UserObserver

  def on_user_before_save
    self.name &&= name.strip_emoji if name_changed?
    self.name = username if name.blank?
  end

  def on_user_before_create
    change_git_modal(true)
  end

  def on_user_after_save
    unless namespace_without_cache
      ns = Namespace.new(owner_id: id, path: username, name:)
      ns.save!(validate: !removed?)
    end
    if username_changed?
      namespace_without_cache.skip_mailer = true if skip_mailer
      namespace_without_cache.update!(path: username)
      update_column(:email, virtual_email) if is_virtual_email?
    end
    if name_changed?
      namespace_without_cache.update!(name:)
    end
  end

  def on_user_after_update
    if encrypted_password_changed?
      update_column(:confirmed_at, Time.now)
    end
  end

  def on_user_after_destroy
    log_info("User \"#{name}\" (#{email}) was removed")
    namespace.try(:destroy)
  end

  def on_user_commit
    prev_changes = previous_changes
    if transaction_include_any_action?([ :create ])
      DrcImportWorker.perform_async(id)
    elsif transaction_include_any_action?([ :update ])
      if prev_changes.has_key?('encrypted_password')
        Notify.delay.reset_password(name, emails.pluck(:email).include?(param_email) ? [ email, param_email ] : [ email ])
      end
      if prev_changes.has_key?('state')
        Repo.created_by(self).pluck(:id).each do |pid|
          RepoChangeRecord.create(action: RepoChangeRecord::UPDATE_RECORD, repo_id: pid)
        end
        if prev_changes['state'][1] == 'blocked'
          tickets.each do |ticket|
            TicketChangeRecord.create(ticket_id: ticket.id, action: TicketChangeRecord::DELETE_RECORD)
          end
          user_namespace_ids = namespaces.pluck(:id)
          Repo.select(:id).where(namespace_id: user_namespace_ids).find_each do |repo|
            RepoChangeRecord.create(action: RepoChangeRecord::DELETE_RECORD, repo_id: repo.id)
          end
        end
      end
    end
    if prev_changes.slice(*%w[name username state]).present?
      UserChangeRecord.create(user_id: id, fields: prev_changes.keys.join(','))
    end
  end
end
