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
#  avatar                 :string(191)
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
  include User::Roles
  include User::TeamMembership
  include User::RepoInteractions
  include User::PullRequestAccess
  include User::Notifications


  include Avatarizable

  OUTSOURCED                   = 1
  SMS_LOGIN_TYPE               = 'sms'
  MAX_CHANGE_USERNAME_NUMBER   = 5
  MAX_CHANGE_USERNMAE_NUMBER   = MAX_CHANGE_USERNAME_NUMBER  # legacy alias
  PASSWORD_INVALID             = -1
  NAMESPACE_IP_INVALID         = -2
  UPDATE_USERNAME_SUCCESS      = 1
  CHANGE_USERNAME_EXCEED_LIMIT = -3
  FETCH_MAX_GPG_KEY_NUM        = 20

  INCLUDE_PLUS_USERNAME = 'gavin.kou+public'

  devise :database_authenticatable, :token_authenticatable, :lockable,
         :recoverable, :rememberable, :trackable, :validatable, :registerable, :confirmable, :timeoutable

  attr_accessor :force_random_password, :operated_action, :param_email, :skip_save_number, :skip_mailer

  # Virtual attribute for authenticating by either username or email
  attr_accessor :login, :access, :login_ip, :account, :login_type, :account_captcha, :verification_code

  enum :authentication_type, { not_limit: 1, hold_id_card: 2, alipay_face: 3 }

  has_one :namespace, -> { where('type IS NULL') }, foreign_key: :owner_id, class_name: 'Namespace'

  def namespace
    association_namespace = association(:namespace)
    unless association_namespace.loaded?
      # @see Namespace.find_by_owner_id_and_type_nil
      association_namespace.target = Namespace.find_by_owner_id_and_type_nil(id)
      association_namespace.set_inverse_instance(association_namespace.target) if association_namespace.target
    end
    super
  end

  has_one  :user_info, dependent: :destroy
  has_one  :user_account_confirm, dependent: :destroy
  has_many :members, dependent: :destroy
  has_many :team_members,     class_name: 'TeamMember',  foreign_key: 'user_id', dependent: :destroy
  has_many :teams,            through: :team_members,    source: :team
  has_many :namespaces,       foreign_key: :owner_id
  has_many :keys,             -> { where('"keys".type IS NULL') }, dependent: :destroy
  has_many :deploy_keys,      -> { where("\"keys\".type = 'DeployKey'") }, dependent: :destroy
  has_many :gpg_keys,         dependent: :destroy
  has_many :associated_namespaces, through: :members, foreign_key: :team_id, class_name: 'Namespace', source: :namespace

  has_many :received_messages,  -> { where('user_id = to_user_id') }, class_name: 'UserMessage', foreign_key: :user_id, dependent: :delete_all
  has_many :user_messages,      foreign_key: :to_user_id,   dependent: :delete_all
  has_many :from_user_messages, class_name: 'UserMessage',  foreign_key: :from_user_id, dependent: :delete_all
  has_many :message_sessions,   dependent: :delete_all
  has_many :contact_sessions,   class_name: 'MessageSession', foreign_key: :contact_id, dependent: :delete_all

  has_many :views,              foreign_key: :creator_id, dependent: :destroy
  has_many :tickets,            dependent: :destroy,      foreign_key: :author_id
  has_many :releases,           dependent: :destroy,      foreign_key: :author_id
  has_many :transfer_confirms,  dependent: :destroy,      foreign_key: :user_id
  has_many :notes,              dependent: :destroy,      foreign_key: :author_id
  has_many :pull_requests,      dependent: :destroy,      foreign_key: :author_id
  has_many :events,             dependent: :delete_all,   foreign_key: :author_id, class_name: 'Event'
  has_many :user_notifications, dependent: :delete_all
  has_many :user_notification_settings, dependent: :destroy
  has_many :assigned_tickets,   foreign_key: :assignee_id, class_name: 'Ticket'

  has_many :created_repos,   class_name: 'Repo',  foreign_key: 'creator_id'
  has_many :forked_repos,    -> { where('repos.parent_id > 0') }, class_name: 'Repo', foreign_key: 'creator_id'
  has_many :repos,           class_name: 'Repo', foreign_key: :creator_id
  has_many :team_repos,      -> { where('repos.team_id > 0') }, class_name: 'Repo', foreign_key: :creator_id
  has_many :user_pinned_repos, dependent: :destroy
  has_many :pinned_repos,    through: :user_pinned_repos, source: :repo
  has_many :own_repos,       foreign_key: :creator_id, class_name: 'Repo'



  has_many :reactions,         dependent: :destroy
  has_many :attach_files,      foreign_key: 'user_id', dependent: :destroy
  has_many :upload_assets
  has_many :app_shakes,        foreign_key: 'user_id', dependent: :destroy
  has_many :oauth_applications, foreign_key: 'user_id', dependent: :destroy
  has_many :oauth_access_grants, foreign_key: 'resource_owner_id', dependent: :destroy
  has_many :oauth_access_tokens, foreign_key: 'resource_owner_id', dependent: :destroy
  has_many :businesses,        foreign_key: 'user_id', dependent: :destroy
  has_many :contributions,     foreign_key: 'user_id', dependent: :destroy
  has_many :emergencies,       dependent: :delete_all
  has_many :coin_logs,         dependent: :destroy
  has_many :ticket_collaborators,  dependent: :delete_all
  has_many :collaborative_tickets, through: :ticket_collaborators, source: :ticket
  has_many :user_statistics,   dependent: :delete_all
  has_many :credentials,       as: :target, dependent: :destroy

  has_many :import_records,    foreign_key: :operator_id, class_name: 'ImportRecord', dependent: :delete_all
  has_many :search_templates,  foreign_key: :user_id, class_name: 'SearchTemplate', dependent: :destroy
  has_many :own_public_repos,  -> { where('repos.visibility = 1') }, foreign_key: :creator_id, class_name: 'Repo'
  has_many :own_private_repos, -> { where('repos.visibility = 0') }, foreign_key: :creator_id, class_name: 'Repo'

  has_many :task_assignments,      as: :assignmentable
  has_many :pull_requests_assign_to_self, through: :task_assignments, source: :targetable, source_type: 'PullRequest'
  has_many :assigned_pull_requests, -> { where("task_type = 'assign'") }, through: :task_assignments, source: :targetable, source_type: 'PullRequest'
  has_many :test_pull_requests,    -> { where("task_type = 'test'") },   through: :task_assignments, source: :targetable, source_type: 'PullRequest'
  has_many :pr_reviewers, class_name: 'PrReviewer', foreign_key: :user_id, dependent: :destroy


  has_many :team_infos,              foreign_key: :inviter_id

  # Validations
  before_validation do
    self.name &&= name.strip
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

  before_validation :generate_password,        on: :create
  before_save       :set_name_from_username
  before_create     :initialize_defaults
  before_save       :ensure_authentication_token
  after_save        :sync_namespace
  after_update      :confirm_on_password_change
  after_destroy     :cleanup_namespace
  after_commit      :process_commit_hooks
  after_commit      :save_change_username_count, on: :update, if: -> { previous_changes.include?('username') && !skip_save_number }
  after_commit      :save_sign_up_ip,             on: :create

  alias_attribute :private_token, :authentication_token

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
  scope :admins,         -> { where('role >= ?', 1) }
  scope :blocked,        -> { where(state: 'blocked') }
  scope :active,         -> { where(state: 'active') }
  scope :alphabetically, -> { order('name ASC') }
  scope :in_team,        ->(team) { where(id: team.member_ids) }
  scope :not_in_team,    ->(team) { where('users.id NOT IN (:ids)', ids: team.member_ids) }
  scope :without_repos,  -> { where('id NOT IN (SELECT DISTINCT(creator_id) FROM repos)') }
  scope :unconfirm,      -> { where(confirmed_at: nil) }
  scope :alive,          -> { where(state: %w[active blocked]) }

  def as_json(options = nil)
    super(options).except('authentication_token', 'oauth2_token', 'admin')
  end

  class << self
    def dropdown_filter
      order('"users".id ASC')
    end

    def find_for_database_authentication(warden_conditions)
      login = (warden_conditions[:email] || warden_conditions[:login]).to_s.strip.downcase
      find_by(email: login) || find_by(username: login)
    end

    def filter(filter_name)
      case filter_name
      when 'admins'    then admins
      when 'blocked'   then blocked
      when 'wop'       then without_repos
      when 'unconfirm' then unconfirm
      when 'multi-email'
        where(id: Email.group(:user_id).having('count(user_id) > 1').pluck(:user_id))
      when 'active'    then active
      else             where(nil)
      end
    end

    def team_search(team, query)
      joins(:team_members)
        .where(members: { team_id: team.id })
        .where('"users".name LIKE :q or "users".username LIKE :q or "users".email LIKE :q or "members".remark LIKE :q',
               q: "%#{query}%")
    end

    def team_search_by_query(query)
      where('"users".name LIKE :q or "users".username LIKE :q or "users".email LIKE :q or "members".remark LIKE :q',
            q: "%#{query}%")
    end

    def format_username(username, path = nil)
      return if username.blank?

      candidate = path.present? ? "#{path}_#{username}" : username
      candidate = username if candidate.size > 35

      if candidate.first.match?(/\d/)
        prefix    = [ *'a'..'z', *'A'..'Z' ].sample(5).join
        candidate = "#{prefix}_#{candidate}"
      end

      candidate[0..34].gsub(/[^a-zA-Z0-9_\-.]/, '_')
    end

    def bound_oauth?(provider, account)
      find_by_oauth(provider, account).present?
    end

    # @return [Hash] maps email/username/id strings to User records
    def where_group_email(emails)
      return {}.freeze if emails.blank?

      all_virtual_domains = [ Email::VIRTUAL ] + Email::VIRTUAL_LEGACY
      user_ids, user_usernames, real_emails = [], [], []

      emails.each do |email|
        email = email.to_s
        next if email.end_with?('@users.noreply.github.com')

        virtual_domain = all_virtual_domains.find { |d| email.end_with?(d) }
        unless virtual_domain
          real_emails << email
          next
        end

        identity = email.split(virtual_domain).first
        if identity == INCLUDE_PLUS_USERNAME
          user_usernames << identity
        elsif identity.include?('+')
          user_ids << identity.split('+').first
        else
          user_usernames << identity
        end
      end

      users = select([ :id, :username, :email ]).active
      users_by_ids        = user_ids.present?       ? users.where(id: user_ids) : []
      users_by_usernames  = user_usernames.present? ? users.where(username: user_usernames) : []
      users_by_emails     = []

      if real_emails.present?
        real_emails.in_groups_of(100, false) do |batch|
          users_by_emails += joins(:emails).active
                               .select('users.id, users.username, emails.email AS email')
                               .where(emails: { email: batch })
        end
      end

      users_hash = (users_by_ids + users_by_usernames + users_by_emails)
                     .uniq(&:email)
                     .each_with_object({}) do |user, hash|
        hash[user.email.downcase]    = user
        hash[user.username.downcase] = user
        hash[user.id.to_s]           = user
      end

      users_hash.define_singleton_method :find_user do |email|
        vd = ([ Email::VIRTUAL ] + Email::VIRTUAL_LEGACY).find { |d| email.end_with?(d) }
        unless vd
          users_hash[email]
        else
          identity = email.split(vd).first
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

      unless email.end_with?(Email::VIRTUAL)
        return Email.find_active_by_email(email)&.user
      end

      identity = email.split(Email::VIRTUAL).first
      return find_by(username: identity) if identity == INCLUDE_PLUS_USERNAME
      identity.include?('+') ? find_by(id: identity.split('+').first) : find_by(username: identity)
    end

    # Resolves username, falling back to historical path redirects.
    def find_by_username(username)
      user = find_by(username:)
      return user if user.present?

      reloaded_name = ResourcePathHistories::NamespacePathHistory.get_current_path_by_history(username)
      username = reloaded_name if reloaded_name.present?
      find_by(username:)
    end

    def find_by_username_or_name(identifier, team = nil)
      user = find_by_username(identifier)
      if team.is_a?(Team)
        user ||= team.all_users.find_by(members: { remark: identifier })
        user ||= team.all_users.find_by(name: identifier)
      end
      user || find_by(name: identifier)
    end

    def find_by_inviter(invite)
      find_by_username(invite)
    end

    def user_devise_authenticate(user, params, request, opts = {}, &block)
      return [ false, 'not_found_in_database' ] unless user

      from_to      = opts.delete(:from_to) || 'login'
      scope        = opts.delete(:scope) || 'user'
      verify_opts  = opts.delete(:verify_opts) || {}
      remote_data  = get_remote_data(request)
      login_ip     = remote_data[:gitskiff_remote_addr]
      user.login_ip  = login_ip
      user.login_type ||= params[scope]['login_type']

      if user.failed_attempts.to_i > 2 && request.env['devise.captcha_validate_result'] != 'succeed'
        [ false, request.env['devise.captcha_validate_result'] ]
      elsif block_given? ? block.call : user.valid_password?(params[scope]['password'])
        [ true, '1' ]
      else
        login = params[scope][:login] || params[scope][:email] || params[:username] || params[:email] rescue nil
        user.failed_attempts.to_i > 2 ? [ false, 'not_found_and_show_captcha' ] : [ false, 'not_found_in_database' ]
      end
    end
  end

  # -------------------------------------------------------------------------
  # Instance methods
  # -------------------------------------------------------------------------

  def to_param
    username
  end

  def gl_id
    "user-#{id}"
  end

  def namespace_repos
    namespace.repos
  end

  def namespace_without_cache
    @namespace_without_cache ||= Namespace.find_by_owner_id_and_type(id, nil)
  end

  def reload_namespace
    @namespace                = nil
    @namespace_without_cache  = nil
  end

  def bio
    user_info&.bio
  end

  def first_name
    name.split.first unless name.blank?
  end

  def name_with_username
    "#{name} (#{username})"
  end

  def web_url
    "#{Gitskiff.config.gitskiff.url}/#{username}"
  end

  def to_hash
    display = name.present? && !name.is_crud_empty? ? name :
              username.present? && !username.is_crud_empty? ? username : email

    {
      id:,
      email: is_keep_email_private? || is_virtual_email? ? virtual_email : (committed_email.email rescue virtual_email),
      name:  display,
      user:  username,
      url:   web_url,
      time:  Time.now
    }
  end

  def signed_off_by_info
    author = display_name.presence || display_username
    "Signed-off-by: #{author} <#{default_commit_email_address}>"
  end

  def default_commit_email_address
    return virtual_email if is_keep_email_private? || emails.whole.blank?
    committed_email&.email
  end

  def pseudo_email
    "#{id}+#{username}#{Email::VIRTUAL}"
  end

  def broken_commit_email
    commit_email = emails.where("emails.confirmed_at IS NOT NULL AND emails.scope & #{Email::SCOPE[:committed][:value]} != 0")
    commit_email.blank? ? pseudo_email : commit_email.first.email
  end

  def all_emails
    emails.map(&:email).append(email)
  end

  def verified_email?(check_email)
    downcased = check_email.downcase
    return confirmed? if email.downcase == downcased
    emails.find_by(email: downcased)&.confirmed? || false
  end

  def require_ssh_key?
    keys.none?
  end

  def can_change_username?
    super_admin?
  end

  def can_select_namespace?
    namespaces.many? || super_admin?
  end

  def can?(action, subject)
    super(self, action, subject)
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

  def limited?
    created_at > 3.months.ago
  end

  def inviter
    User.find(inviter_id) unless inviter_id == 0
  end

  def invited_users
    User.where(inviter_id: id)
  end

  def blocked_user?
    blocked?
  end

  def timeout_in
    @timeout_in ||= 1.year
  end

  def timeout_in=(time)
    @timeout_in = time
  end

  def update_avatar_from_url(url)
    return nil unless url.match?(/\Ahttps?:\/\//i)
    update_column(:avatar, url)
  rescue => ex
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}"
    nil
  end

  # Returns the TeamRole for this user in the repo's team, or nil for personal repos / non-members.
  def repo_role(repo)
    return nil unless repo.in_team?
    team_role(repo.namespace)
  end

  # True if the user can read the repo (is owner, or team member with read access, or repo is public).
  def can_read_repo?(repo)
    return true if repo.visibility_public?
    return true if repo.owner == self
    return false unless repo.in_team?
    role = repo_role(repo)
    role&.read_repo? || role&.global_read_repo?
  end

  # True if the user can write (push) to the repo.
  def can_write_repo?(repo)
    return true if repo.owner == self
    return false unless repo.in_team?
    role = repo_role(repo)
    role&.push_repo? || role&.global_push_repo?
  end

  # True if the user has admin/master level access to the repo.
  def can_admin_repo?(repo)
    return true if repo.owner == self
    return false unless repo.in_team?
    role = repo_role(repo)
    role&.global_setting_repo?
  end

  # True if the user can merge pull requests on the repo.
  def can_merge_repo?(repo)
    return true if repo.owner == self
    return false unless repo.in_team?
    role = repo_role(repo)
    role&.merge_pr_repo? || role&.global_merge_pr_repo?
  end

  # Legacy shim — kept so call-sites not yet migrated still compile.
  # Returns 0 (no access) or 40 (master-equivalent) to satisfy >=MASTER comparisons.
  def get_access(subject)
    return 0 unless subject.is_a?(Repo)
    return 40 if can_admin_repo?(subject)
    return 30 if can_write_repo?(subject)
    return 10 if can_read_repo?(subject)
    0
  end


  def manage_deploy_key?(key)
    return false if key.blank? || key.system?
    id == key.user_id || can?(:setting, key.first_repo)
  end




  def nickname(viewer, team = nil)
    return display_name unless viewer.is_a?(User)

    if team.is_a?(Team) && team.member(viewer).present?
      member_remark = team.member(id)&.remark
      return member_remark if member_remark.present?
    end

    display_name
  end

  LAST_PUSH_EVENT_CACHE_KEY = 'LAST_PUSH_EVENT_CACHE_KEY'

  def last_push_event_cache_key
    "#{LAST_PUSH_EVENT_CACHE_KEY}_#{id}"
  end

  def recent_push
    event_id = Rails.cache.read(last_push_event_cache_key)
    Event.find_by_id(event_id.to_i) if event_id.present?
  rescue
    nil
  end

  def cache_recent_push(event_id)
    Rails.cache.write(last_push_event_cache_key, event_id.to_s, expires_in: 1.hour) if event_id.present?
  end

  def clear_recent_push_cache
    Rails.cache.delete(last_push_event_cache_key)
  end

  def gpg_cache_key
    CacheKey.user_gpg_keys_cache_key(id)
  end

  def fetch_valid_gpg_keys
    Rails.cache.fetch(gpg_cache_key, expires_in: 1.minute) do
      gpg_keys.limit(FETCH_MAX_GPG_KEY_NUM).select(&:verified?).map(&:key).join("\n")
    end
  end

  def update_invalid_gpg_signatures
    gpg_keys.each(&:update_invalid_gpg_signatures)
  end

  def contributions_hash(now_time = Time.now)
    @contributions_hash ||= begin
      result     = {}
      begin_time = now_time - 1.year
      date       = begin_time

      while date <= now_time
        result[date.to_s(:date_consec)] = 0
        date += 1.day
      end

      contributions.between_times_with_date_time(begin_time.beginning_of_day, now_time.end_of_day)
                   .select('date_time, count')
                   .each do |c|
        key = c.date_time&.to_time&.to_s(:date_consec)
        result[key] = c.count if result.key?(key)
      end

      result
    end
  end

  def pull_counts
    stat_types = [ AccessLog::SSH_PULL, AccessLog::HTTP_PULL ]
    Adapters::AccessLog.user_access_log_count(
      { user_ids: [ id ], stat_types:, earliest_created_at: created_at.to_i }
    ) { access_logs.where(stat_type: stat_types).count }
  end

  def push_counts
    stat_types = [ AccessLog::SSH_PUSH, AccessLog::HTTP_PUSH ]
    Adapters::AccessLog.user_access_log_count(
      { user_ids: [ id ], stat_types:, earliest_created_at: created_at.to_i }
    ) { access_logs.where(stat_type: stat_types).count }
  end

  def contribution_counts
    now_time   = Time.now
    begin_time = now_time - 1.month
    contributions.between_times_with_date(begin_time, now_time.end_of_day)
                 .sum { |c| c.contribution.scan(/,/).size }
  end

  def namespace_id
    namespace&.id
  end

  def has_active_email?
    emails.present?
  end

  def login_ip_first
    login_ip.split(',').first if login_ip.present?
  end

  def last_sign_in_ip_first
    last_sign_in_ip.present? ? last_sign_in_ip.split(',').first : ''
  end

  def login_from_frequent_ip?(ip = login_ip_first)
    return true if IpAnalysis.lan_ip?(ip)
    return true if current_sign_in_ip.include?(ip) || last_sign_in_ip.include?(ip)
    return true if [ ip, current_sign_in_ip, last_sign_in_ip ].any?(&:blank?)

    login_province   = SM.find_by_ip(ip)[:province]
    current_province = SM.find_by_ip(current_sign_in_ip.to_s.split(',').first)[:province]
    last_province    = SM.find_by_ip(last_sign_in_ip.to_s.split(',').first)[:province]
    login_province == current_province || login_province == last_province
  rescue => e
    Gitskiff::AppLogger.error("#{self.class.name}.#{__method__} #{e.message}")
    true
  end

  def set_login_ip(ip)
    self.login_ip = ip
    update_current_sign_in_at
  end

  def update_current_sign_in_at
    update_column(:current_sign_in_at, Time.now) if current_sign_in_at.to_i < Time.now.beginning_of_day.to_i
  end

  def reset_forced_out
    update_attribute(:forced_out, false)
  end

  def remote_fetch_queue_key
    @remote_fetch_queue_key ||= "remote_fetch_queue_#{id}_#{Time.now.to_s(:date_consec)}"
  end

  def local_fetch_queue_key
    @local_fetch_queue_key ||= "local_fetch_queue_#{id}_#{Time.now.to_s(:date_consec)}"
  end

  def remote_fetch_queue
    @remote_fetch_queue ||= Rails.cache.get(remote_fetch_queue_key).to_i
  end

  def local_fetch_queue
    @local_fetch_queue ||= Rails.cache.get(local_fetch_queue_key).to_i
  end

  def inc_remote_fetch_queue
    Rails.cache.incr(remote_fetch_queue_key)
  end

  def dec_remote_fetch_queue
    Rails.cache.decr(remote_fetch_queue_key) > 0 || Rails.cache.delete_multi(Array(remote_fetch_queue_key))
  end

  def inc_local_fetch_queue
    Rails.cache.incr(local_fetch_queue_key)
  end

  def dec_local_fetch_queue
    Rails.cache.decr(local_fetch_queue_key) > 0 || Rails.cache.delete_multi(Array(local_fetch_queue_key))
  end

  def valid_password?(pwd, team_check = false, from = nil)
    super(pwd)
  end

  def update_password(params)
    current_password = params.delete(:current_password)

    if params[:password].blank?
      params.delete(:password)
      params.delete(:password_confirmation) if params[:password_confirmation].blank?
    end

    passwd_hash = { password: params[:password], password_confirmation: params[:password_confirmation] }

    result = if valid_password?(current_password) && passwd_hash[:password].present? && current_password != passwd_hash[:password]
               update(passwd_hash)
             else
               assign_attributes(passwd_hash)
               valid?
               if current_password == passwd_hash[:password]
                 errors.add(:current_password, :repeated)
               else
                 errors.add(:current_password, current_password.blank? ? :blank : :invalid)
               end
               false
             end

    clean_up_passwords
    result
  end

  def force_change_password(params)
    update({
      password:              params[:password],
      password_confirmation: params[:password_confirmation],
      need_change_password:  false
    })
    clean_up_passwords
  end

  def reset_password_to_default
    update!({
      password:              Settings.gitskiff.default_password,
      password_confirmation: Settings.gitskiff.default_password,
      need_change_password:  is_database? && true
    })
  end

  def generate_reset_password_token!
    raw, enc = Devise.token_generator.generate(self.class, :reset_password_token)
    self.reset_password_token   = enc
    self.reset_password_sent_at = Time.now.utc
    save(validate: false)
    raw
  end

  def send_confirmation_instructions
    if unconfirmed_email.present?
      @reconfirmation_required = false
      generate_confirmation_token! unless @raw_confirmation_token
      send_devise_notification(:confirmation_instructions, @raw_confirmation_token, confirmation_instructions_opts)
    else
      super
    end
  end


  def confirmation_required?
    super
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

  def create_or_update_user_info(args)
    return unless args.present?

    existing = UserInfo.find_by(user_id: id)
    if existing
      existing.update(args)
    else
      create_user_info(args.merge(user_id: id))
    end
  end

  # Username change rate limiting (moved from ChangePathNumber concern)
  def change_username_exceed_limit?
    change_username_count >= MAX_CHANGE_USERNAME_NUMBER
  end

  def surplus_change_username_count
    MAX_CHANGE_USERNAME_NUMBER - change_username_count
  end

  def change_username_count
    ttl = Rails.cache.ttl(CacheKey.change_username_number_cahce_key(self.class.to_s, id))
    refresh_change_username_count if ttl.to_i / 60 / 60 / 24 > 30
    Rails.cache.read(CacheKey.change_username_number_cahce_key(self.class.to_s, id)).to_i
  end

  def save_change_username_count
    Rails.cache.write(
      CacheKey.change_username_number_cahce_key(self.class.to_s, id),
      change_username_count + 1,
      expires_in: Time.now.end_of_month - Time.now
    )
  end

  def refresh_change_username_count
    Rails.cache.delete(CacheKey.change_username_number_cahce_key(self.class.to_s, id))
  end

  # Account confirmation (moved from HasUserAccountConfirm concern)
  ACCOUNT_CONFIRM_EXPIRE_TIME   = 7.days
  ACCOUNT_CONFIRM_REMINDER_TIME = 90.days

  def create_or_update_account_confirm(args)
    return unless args.present?
    args = args.slice(:token, :token_expires_in, :reminder_at, :confirmed)
    if account_confirm = UserAccountConfirm.find_by(user_id: id)
      account_confirm.update(args)
    else
      create_user_account_confirm(args)
    end
  end

  def need_confirm_account?
    if (last_sign_in_at.present? && last_sign_in_at <= (Time.now - ACCOUNT_CONFIRM_REMINDER_TIME)) ||
       (user_account_confirm.present? && user_account_confirm.need_confirm?)
      token = OauthAccessToken.generate({ user_id: id })
      create_or_update_account_confirm({ reminder_at: nil, token:, token_expires_in: Time.now + ACCOUNT_CONFIRM_EXPIRE_TIME })
      return true
    end
    false
  end

  private

  def after_block
  end

  def after_remove
    if team
      errors.add(:base, 'Cannot delete a user who belongs to or owns a team.')
      raise ActiveRecord::Rollback
    end

    previous_state = aasm.from_state.to_s
    User::DestroyJob.set(wait: 1.second).perform_later(id, previous_state)
  end

  def generate_password
    if force_random_password
      self.password = self.password_confirmation = Devise.friendly_token.first(8)
    end
  end

  def confirmation_instructions_opts
    {
      to:            unconfirmed_email,
      subject:       'Gitskiff - Email address change confirmation',
      template_name: 'reconfirmation_instructions'
    }
  end


  def namespace_uniq
    errors.add(:username, 'has already been taken') if Namespace.exist_path?(username)
  end

  def email_valid
    errors.add(:email, 'has already been registered') if Email.find_active_by_email(email).present?
  end

  def save_sign_up_ip
    current_ip = Gitskiff::SafeRequestStore.store[:request]&.headers&.[]('X-Forwarded-For')
    unless current_ip.present?
      return Gitskiff::AppLogger.info "user_#{id} save_sign_up_ip failed"
    end

    current_ip = current_ip.split(',').first
    info       = { sign_up_ip: current_ip, sign_up_area: SM.find_by_ip(current_ip).values.join('-') }
    create_or_update_user_info(info)
  end

  # Callbacks migrated from UserObserver

  def set_name_from_username
    self.name = name.strip_emoji if name_changed?
    self.name = username if name.blank?
  end

  def initialize_defaults
    change_git_modal(true)
  end

  def sync_namespace
    unless namespace_without_cache
      ns = Namespace.new(owner_id: id, path: username, name:)
      ns.save!(validate: !removed?)
    end

    if username_changed?
      namespace_without_cache.skip_mailer = true if skip_mailer
      namespace_without_cache.update!(path: username)
      update_column(:email, virtual_email) if is_virtual_email?
    end

    namespace_without_cache.update!(name:) if name_changed?
  end

  def confirm_on_password_change
    update_column(:confirmed_at, Time.now) if encrypted_password_changed?
  end

  def cleanup_namespace
    log_info("User \"#{name}\" (#{email}) was removed")
    namespace&.destroy
  end

  def process_commit_hooks
    prev_changes = previous_changes

    if transaction_include_any_action?([ :create ])
      User::DrcImportJob.perform_later(id)
    elsif transaction_include_any_action?([ :update ])
      if prev_changes.key?('encrypted_password')
        extra_email = emails.pluck(:email).include?(param_email) ? [ email, param_email ] : [ email ]
        Notify.delay.reset_password(name, extra_email)
      end

    end

  end
end
