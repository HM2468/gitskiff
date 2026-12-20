# encoding: utf-8

# == Schema Information
#
# Table name: users(Users)
#
#  id                     :integer          not null, primary key
#  admin                  :boolean          default(FALSE), not null
#  avatar                 :string
#  confirmation_sent_at   :datetime
#  confirmation_token     :string(64)
#  confirmed_at           :datetime
#  email                  :string
#  encrypted_password     :string(80)
#  failed_attempts        :integer          default(0)
#  locked_at              :datetime
#  motto                  :string           default("Hi, every one!"), not null
#  name                   :string
#  need_change_password   :boolean          default(FALSE), not null
#  remember_created_at    :datetime
#  reset_password_sent_at :datetime
#  reset_password_token   :string(64)
#  role                   :integer          default(0)
#  sign_in_count          :integer          default(0)
#  state                  :string(20)
#  username               :string
#  created_at             :datetime
#  updated_at             :datetime
#
# Indexes
#
#  idx_users_admin                 (admin)
#  idx_users_name                  (name)
#  idx_users_username              (username)
#  uq_users_confirmation_token     (confirmation_token) UNIQUE
#  uq_users_email                  (email) UNIQUE
#  uq_users_reset_password_token   (reset_password_token) UNIQUE
#

class User < ActiveRecord::Base
  include PunditCan
  include Avatarizable
  include AASM

  ADMINS = {
    SUPER_ADMIN: 0xFFFF
  }.freeze

  # One bit in users.role per panel of the admin dashboard, granted by a super
  # admin (Admin::UsersController) and checked by Admin::BaseController.panel.
  # Inside 0xFFFF, so a super admin opens every panel.
  ADMIN_PANELS = {
    users:           0x10,
    system_settings: 0x20,
    sidekiq:         0x40,
    repositories:    0x80,
    teams:           0x100
  }.freeze
  ADMIN_ROLE_BITS = ADMIN_PANELS.values.reduce(:|)

  # Password of the accounts created by db/seeds (admin and demo users). It is
  # public, so those accounts are seeded with need_change_password and must
  # choose their own password at the first sign-in.
  INITIAL_PASSWORD = 'gitskiff123'

  # Capability bits in users.role, granted per user by a super admin
  # (Admin::UsersController). Inside 0xFFFF, so a super admin holds
  # them all; not admin roles, see admin_role?
  PERMISSIONS = {
    CREATE_TEAM: 0x8
  }.freeze

  devise :database_authenticatable, :lockable,
         :recoverable, :rememberable, :validatable, :registerable, :confirmable, :timeoutable

  attr_accessor :force_random_password, :operated_action, :param_email, :skip_save_number, :skip_mailer

  # Virtual attribute for authenticating by either username or email
  attr_accessor :login, :access, :login_ip, :account, :login_type, :account_captcha, :verification_code


  has_one :namespace, foreign_key: :entity_id, primary_key: :id, class_name: 'Namespace'

  def namespace
    association_namespace = association(:namespace)
    unless association_namespace.loaded?
      association_namespace.target = Namespace.find_by(entity_id: id, kind: 'user')
      association_namespace.set_inverse_instance(association_namespace.target) if association_namespace.target
    end
    super
  end

  has_many :team_members, class_name: 'TeamMember', foreign_key: 'user_id', dependent: :destroy
  has_many :cicd_integrations, class_name: 'Cicd::Integration', foreign_key: :bot_user_id, inverse_of: :bot_user
  has_many :triggered_check_runs, class_name: 'Checks::Run', foreign_key: :triggered_by_id, inverse_of: :triggered_by
  has_many :repo_members, dependent: :destroy
  has_many :teams,            through: :team_members,    source: :team
  has_many :namespaces,       foreign_key: :owner_id
  has_many :keys,             -> { where('"keys".type IS NULL') }, dependent: :destroy
  has_many :deploy_keys,      -> { where("\"keys\".type = 'DeployKey'") }, dependent: :destroy
  has_many :gpg_keys,         dependent: :destroy
  has_many :personal_access_tokens, dependent: :destroy
  has_many :tickets,            dependent: :destroy,      foreign_key: :author_id
  has_many :releases,           dependent: :destroy,      foreign_key: :author_id
  has_many :comment,              dependent: :destroy,      foreign_key: :author_id
  has_many :pull_requests,      dependent: :destroy,      foreign_key: :author_id
  has_many :events,             dependent: :delete_all,   foreign_key: :author_id, class_name: 'Event'
  has_many :assigned_tickets,   foreign_key: :assignee_id, class_name: 'Ticket'
  has_many :repos,             class_name: 'Repo', foreign_key: :creator_id
  has_many :own_repos,         foreign_key: :creator_id, class_name: 'Repo'
  has_many :user_pinned_repos, dependent: :destroy
  has_many :attach_files,      foreign_key: 'user_id', dependent: :destroy
  has_many :oauth_applications, foreign_key: 'user_id', dependent: :destroy
  has_many :oauth_access_grants, foreign_key: 'resource_owner_id', dependent: :destroy
  has_many :notify_deliveries,  -> { where(recipient_type: 'User') },
           foreign_key: :recipient_id, class_name: 'NotifyDelivery', dependent: :destroy
  has_many :notify_preferences, foreign_key: :user_id, class_name: 'NotifyPreference', dependent: :destroy
  has_many :oauth_access_tokens, foreign_key: 'resource_owner_id', dependent: :destroy
  has_many :ticket_collaborators,  dependent: :delete_all
  has_many :pr_reviewers, class_name: 'PrReviewer', foreign_key: :user_id, dependent: :destroy
  has_many :emails, dependent: :delete_all, inverse_of: :user

  # Validations
  before_validation do
    self.name &&= name.strip
  end

  validates :name, presence: true,
            length: { maximum: 60 },
            format: { with: Gitskiff::Regex::NAMESPACE_NAME },
            if: -> { new_record? || name_changed? }
  validates :username, presence: true, uniqueness: { case_sensitive: false }, allow_nil: false,
            exclusion: { in: Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS },
            length: { within: 2..35 },
            format: { with: Gitskiff::Regex::USERNAME, message: :format },
            if: -> { username_changed? && !skip_save_number }
  validate :namespace_uniq, if: :username_changed?
  validate :email_valid, on: :create

  before_validation :generate_password,        on: :create
  before_save       :set_name_from_username
  after_create      :create_primary_email_record,  unless: :virtual_email?
  after_create      :create_mcp_oauth_application
  after_save        :sync_namespace
  after_update      :confirm_on_password_change
  after_update      :confirm_primary_email_record, if: :saved_change_to_confirmed_at?, unless: :virtual_email?
  after_destroy     :cleanup_namespace
  after_commit      :process_commit_hooks

  delegate :path, to: :namespace, allow_nil: true, prefix: true

  aasm column: :state, whiny_transitions: false do
    state :active, initial: true
    state :blocked
    state :removed

    event :block do
      transitions from: :active, to: :blocked
    end

    event :activate do
      transitions from: :blocked, to: :active
    end

    event :remove, after: :after_remove do
      # AASM reads :any as a state name, so the source states are listed
      transitions from: %i[active blocked], to: :removed
    end
  end

  # Scopes
  scope :active,         -> { where(state: 'active') }
  # Users granted the bit individually (super admins hold it implicitly)
  scope :team_creators,  lambda {
    where('users.role & :bit = :bit AND users.role & :super <> :super',
          bit: PERMISSIONS[:CREATE_TEAM], super: ADMINS[:SUPER_ADMIN])
  }

  def as_json(options = nil)
    super(options).except('admin')
  end

  def super_admin? = role & ADMINS[:SUPER_ADMIN] == ADMINS[:SUPER_ADMIN]

  # May open at least one admin panel, i.e. the admin dashboard
  def admin_role?
    (role & ADMIN_ROLE_BITS).positive?
  end

  def admin_panel?(panel)
    bit = ADMIN_PANELS.fetch(panel)
    role & bit == bit
  end

  def admin_panels = ADMIN_PANELS.keys.select { admin_panel?(it) }

  # Instance-wide team authority without a persisted membership or owner change.
  def team_admin? = !blocked? && admin_panel?(:teams)

  def accessible_teams
    team_admin? ? Team.all : teams
  end

  def can_create_team? = role & PERMISSIONS[:CREATE_TEAM] == PERMISSIONS[:CREATE_TEAM]

  # The roles a super admin assigns in the admin panel. The admin column
  # (global repo / team access) follows the super admin role.
  def assign_admin_roles(super_admin:, can_create_team:, panels: [])
    bits = role.to_i & ~ADMINS[:SUPER_ADMIN]
    bits |= ADMINS[:SUPER_ADMIN] if super_admin
    bits |= PERMISSIONS[:CREATE_TEAM] if can_create_team
    panels.each { bits |= ADMIN_PANELS.fetch(it) }
    self.role  = bits
    self.admin = super_admin
  end

  # Removing a user destroys the namespaces it owns, so owners of a team
  # namespace must hand the team over first
  def removable?
    !Team.exists?(owner_id: id) && !namespaces.where.not(kind: 'user').exists?
  end

  # Blocked and removed users cannot sign in; Devise also signs them out of
  # live sessions on their next request
  def active_for_authentication?
    super && active?
  end

  def inactive_message
    active? ? super : :blocked
  end

  def manager_gpg_whitelist?
    id == Settings.gitskiff['gpg_whitelist_administrator_id']
  end

  class << self
    def virtual_email_for(username, id: nil)
      local_part = id.present? ? "#{id}+#{username}" : username
      "#{local_part}#{Email::VIRTUAL}"
    end

    def find_for_database_authentication(warden_conditions)
      login = (warden_conditions[:email] || warden_conditions[:login]).to_s.strip.downcase
      Email.find_active_by_email(login)&.user || find_by(email: login) || find_by(username: login)
    end

    # Username or email sent by the git gateways (LFS token, Subversion authorize)
    def find_by_login(login)
      find_for_database_authentication(login:)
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

    # @return [Hash] maps email/username/id strings to User records
    # The active user a commit's author email belongs to (where_group_email's
    # matching: a registered email, or the user's virtual email), nil otherwise
    def find_by_commit_email(email)
      email = email.to_s.downcase
      return if email.blank?

      users = where_group_email([ email ])
      users.find_user(email) if users.respond_to?(:find_user)
    end

    def where_group_email(emails)
      return {}.freeze if emails.blank?

      user_ids, user_usernames, real_emails = [], [], []

      emails.each do |email|
        email = Email.normalize(email)
        next if email.end_with?('@users.noreply.github.com')

        virtual_domain = email.end_with?(Email::VIRTUAL) ? Email::VIRTUAL : nil
        unless virtual_domain
          real_emails << email
          next
        end

        identity = email.split(virtual_domain).first
        if identity.include?('+')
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
        vd = email.end_with?(Email::VIRTUAL) ? Email::VIRTUAL : nil
        unless vd
          users_hash[email]
        else
          identity = email.split(vd).first
          if identity.include?('+')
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
      email = Email.normalize(email)

      unless email.end_with?(Email::VIRTUAL)
        return Email.find_active_by_email(email)&.user
      end

      identity = email.split(Email::VIRTUAL).first
      identity.include?('+') ? find_by(id: identity.split('+').first) : find_by(username: identity)
    end

    # Resolves a username, falling back to a former one: a renamed user's
    # namespace keeps the old path as an alias (NsPathHistory), and the
    # username is that namespace's path
    def find_by_username(username)
      find_by(username:) || Namespace.find_by_path(username, kind: 'user')&.user
    end

    # A username anywhere, else a remark or display name within team only:
    # a bare display name could match any user of the instance.
    def find_by_username_or_name(identifier, team = nil)
      user = find_by_username(identifier)
      return user if user || !team.is_a?(Team)

      team.all_users.find_by(members: { remark: identifier }) || team.all_users.find_by(name: identifier)
    end
  end

  def cared_pull_requests
    PullRequest.cared(self)
  end

  def can_change_pr_target_branch?(pull_request)
    !pull_request.merged? && can?(:update, pull_request)
  end

  def can_change_pr_reviewer?(pull_request)
    !pull_request.merged? && can?(:update, pull_request)
  end

  # Repos under the user's personal namespace. Ownership follows the namespace,
  # not creator_id (creator_id is kept after a repo is transferred away).
  def personal_repos
    namespace ? Repo.in_namespace(namespace) : Repo.none
  end

  def all_admin_repos
    @all_admin_repos ||= begin
      team_ids = team_members.includes(:team_role).filter_map { |m| m.team if repo_admin_member?(m) }
      repo_ids = personal_repos.pluck(:id)
      repo_ids += Repo.where(team_id: team_ids).pluck('repos.id')
      Repo.where(id: repo_ids.flatten.uniq)
    end
  end

  def to_param
    username
  end

  def virtual_email
    self.class.virtual_email_for(username, id:)
  end

  def virtual_email?
    email.to_s.end_with?(Email::VIRTUAL)
  end

  def primary_email
    emails.primary.first
  end

  def commit_email
    emails.commit.first
  end

  def primary_email_address
    primary_email&.email || email
  end

  # Password and security mail (Devise, the security system notices)
  def security_email_address
    emails.security.first&.email || primary_email_address
  end

  # Every other notification mail
  def notification_email_address
    emails.notification.first&.email || primary_email_address
  end

  def commit_email_address
    commit_email&.email || primary_email_address
  end

  def all_emails
    emails.pluck(:email).append(email).compact.uniq
  end

  def verified_email?(check_email)
    normalized_email = Email.normalize(check_email)
    return false if normalized_email.blank?
    return confirmed? if email.to_s.downcase == normalized_email

    emails.where.not(confirmed_at: nil).exists?(email: normalized_email)
  end

  # The addresses this user's own commits may carry: every verified one, not
  # only the commit role's (that one only authors web commits)
  # @return Array<String>
  def commit_emails
    all_emails.append(virtual_email).uniq
  end

  def reload_namespace
    @namespace                = nil
    @namespace_without_cache  = nil
  end

  def to_hash
    display = name.present? && !name.is_crud_empty? ? name :
              username.present? && !username.is_crud_empty? ? username : email

    {
      id:,
      email: default_commit_email_address,
      name:  display,
      user:  username,
      url:   web_url,
      time:  Time.current
    }
  end

  def display_name
    name.presence || username
  end

  def signed_off_by_info
    "Signed-off-by: #{display_name} <#{default_commit_email_address}>"
  end

  def default_commit_email_address
    commit_email_address
  end

  def can?(action, subject)
    super(self, action, subject)
  end

  def timeout_in
    @timeout_in ||= 1.year
  end

  def timeout_in=(time)
    @timeout_in = time
  end

  def has_team_membership?
    return @_has_team_membership if defined?(@_has_team_membership)

    @_has_team_membership = team_members.exists?
  end

  def in_the_team?(team)
    team = Team.find_by(path: team) if team.is_a?(String)
    return false unless team.is_a?(Team)

    team_admin? || team_member(team).present?
  end

  def team_member(team)
    @team_member ||= {}
    @team_member[team.id] ||= team.member(id)
  end

  def team_role(team)
    return TeamRole.system(TeamRole::OWNER) if team && team_admin?

    team_member(team)&.team_role
  end

  def team_member_remark(team = nil)
    return name unless team.is_a?(Team)

    team_member(team)&.remark.presence || name
  end

  def pundit?(action, team)
    return true if admin?

    member = team_member(team)
    return false if member.blank? && !team_admin?

    role = team_role(team)
    return true if role.respond_to?(:"global_#{action}?") && role.send(:"global_#{action}?")

    role.send(:"#{action}?")
  end

  def admin_team_repo_ids(team)
    @admin_team_repo_ids ||= {}
    @admin_team_repo_ids[team.id] ||= if team_admin? || repo_admin_member?(team_member(team))
      team.team_repo_ids
                                      else
      team.repos_by_user(self).pluck(:id)
                                      end
  end

  # Returns the TeamRole for this user in the repo's team, or nil for personal repos / non-members.
  def repo_role(repo)
    return nil unless repo.team_scoped?
    team_role(repo.team)
  end

  # Effective repo access level: the single entry point for repo permission checks.
  # max(team-role level, explicit repo_members level, visibility floor).
  def repo_access_level(repo)
    @repo_access_level ||= {}
    @repo_access_level[repo.id] ||= compute_repo_access_level(repo)
  end

  # The same level for many repositories at once ({ repo_id => level }) —
  # list pages: the explicit grants are read in one query instead of one per
  # repository.
  def repo_access_levels(repos)
    repos = repos.to_a
    # pluck returns the enum key ("owner"); the rule below works on the integer
    grants = RepoMember.where(user_id: id, repo_id: repos.map(&:id))
                       .pluck(:repo_id, :access_level).to_h
                       .transform_values { |level| RepoMember.access_levels.fetch(level) }
    repos.to_h { |repo| [ repo.id, compute_repo_access_level(repo, grants[repo.id].to_i) ] }
  end

  # True if the user can read the repo.
  def can_read_repo?(repo)
    return true if repo.visibility_public?

    repo_access_level(repo) >= RepoMember::READER
  end

  # True if the user can write (push) to the repo.
  def can_write_repo?(repo)
    repo_access_level(repo) >= RepoMember::DEVELOPER
  end

  # True if the user has admin level access to the repo (settings, member management).
  def can_admin_repo?(repo)
    repo_access_level(repo) >= RepoMember::ADMIN
  end

  # True if the user can merge pull requests on the repo.
  def can_merge_repo?(repo)
    repo_access_level(repo) >= RepoMember::MAINTAINER
  end

  # True if the user owns the repo (explicit owner membership or transitional fallback).
  def owns_repo?(repo)
    repo_access_level(repo) >= RepoMember::OWNER
  end

  # member_level: the explicit repo_members level, already looked up (its
  # own query when given a single repository)
  def compute_repo_access_level(repo, member_level = repo_member_level(repo))
    return RepoMember::OWNER if repo.team_scoped? && team_admin?

    # A member locked by the team is a stranger to its repositories: no role,
    # no grant — only what a public repository gives every signed-in user
    if repo.team_scoped? && locked_team_member?(repo.team)
      return repo.visibility_public? ? RepoMember::READER : RepoMember::NO_ACCESS
    end
    return RepoMember::OWNER if admin?
    # Transitional fallback until owner backfill has proven stable; remove afterwards.
    return RepoMember::OWNER if repo_owner_id(repo) == id

    # No role for a non-member of the team (outside collaborators, visitors of a public repository)
    levels = [ member_level ]
    levels << repo_role(repo)&.repo_access_level.to_i if repo.team_scoped?
    levels << RepoMember::READER if repo.visibility_public?
    levels.max
  end
  private :compute_repo_access_level

  # Repo#owner (the namespace owner, else the creator) by id — a list checks
  # it per row, without loading the user
  def repo_owner_id(repo)
    repo.namespace ? repo.namespace.owner_id : repo.creator_id
  end
  private :repo_owner_id

  # True when the user is a member of the team but locked by it
  def locked_team_member?(team)
    team_member(team)&.active? == false
  end

  # The explicit repo_members level (0 without a record)
  def repo_member_level(repo)
    member = RepoMember.find_by(repo_id: repo.id, user_id: id)
    return 0 unless member

    RepoMember.access_levels[member.access_level]
  end

  # An active team membership whose role holds Repo Admin or above
  def repo_admin_member?(member)
    member.present? && member.active? && member.team_role.repo_access_level.to_i >= RepoMember::ADMIN
  end
  private :repo_admin_member?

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

  def gpg_cache_key
    CacheKey.user_gpg_keys(id)
  end

  def update_invalid_gpg_signatures
    gpg_keys.each(&:update_invalid_gpg_signatures)
  end

  def namespace_id
    namespace&.id
  end

  def has_active_email?
    emails.present?
  end

  def remote_fetch_queue
    @remote_fetch_queue ||= Rails.cache.read(fetch_queue_key(:remote)).to_i
  end

  def local_fetch_queue
    @local_fetch_queue ||= Rails.cache.read(fetch_queue_key(:local)).to_i
  end

  def inc_remote_fetch_queue = Rails.cache.increment(fetch_queue_key(:remote))
  def inc_local_fetch_queue  = Rails.cache.increment(fetch_queue_key(:local))

  def dec_remote_fetch_queue
    key = fetch_queue_key(:remote)
    Rails.cache.decrement(key) > 0 || Rails.cache.delete_multi(Array(key))
  end

  def dec_local_fetch_queue
    key = fetch_queue_key(:local)
    Rails.cache.decrement(key) > 0 || Rails.cache.delete_multi(Array(key))
  end

  def reset_password_to_default
    update!({
      password:              Settings.gitskiff.default_password,
      password_confirmation: Settings.gitskiff.default_password,
      need_change_password: true
    })
  end

  def cancellation_notify(opts = {})
    send_devise_notification(:cancellation_notify, opts)
  end

  # Devise mails about the password and the lock go to the security address;
  # confirmation instructions stay on the address being confirmed.
  SECURITY_MAILS = %i[reset_password_instructions password_change unlock_instructions].freeze

  def send_devise_notification(notification, *args)
    if SECURITY_MAILS.include?(notification)
      opts = args.extract_options!
      args << opts.merge(to: security_email_address)
    end
    super
  end

  private

  def namespace_without_cache
    @namespace_without_cache ||= Namespace.find_by(entity_id: id, kind: 'user')
  end

  def create_primary_email_record
    primary_record = emails.build(
      email: self.email,
      state: confirmed_at ? :active : :imported,
      bits: Email::INIT_BITS,
      confirmation_token:,
      confirmation_sent_at:,
      confirmed_at:
    )
    primary_record.skip_send_confirmation_email(true)
    primary_record.save!
  end

  # One dedicated MCP OAuth application per account (see
  # OauthApplication.create_mcp_application!). A failure here must never
  # break the signup itself; seeds / rails runner backfill can repair it.
  def create_mcp_oauth_application
    OauthApplication.create_mcp_application!(self)
  rescue StandardError => e
    Gitskiff::AppLogger.error "MCP application creation failed for user #{id}: #{e.message}"
  end

  def confirm_primary_email_record
    return if confirmed_at.blank?
    emails.without_state(:active).find_by(email:)&.confirm!
  end

  def web_url
    Gitskiff.config.gitskiff.url + Rails.application.routes.url_helpers.user_profile_path(username)
  end

  # Callers check removable? first
  def after_remove
    previous_state = aasm.from_state.to_s
    User::DestroyJob.set(wait: 1.second).perform_later(id, previous_state)
  end

  def fetch_queue_key(kind)
    "#{kind}_fetch_queue_#{id}_#{Time.current.to_fs(:date_consec)}"
  end

  def generate_password
    if force_random_password
      self.password = self.password_confirmation = Devise.friendly_token.first(8)
    end
  end

  # The namespace's own former paths are left out, so a user may take a
  # former username back
  def namespace_uniq
    errors.add(:username, 'has already been taken') if Namespace.path_taken?(username, namespace_id: namespace_without_cache&.id)
  end

  def email_valid
    errors.add(:email, 'has already been registered') if Email.find_active_by_email(email).present?
  end

  # Callbacks migrated from UserObserver

  def set_name_from_username
    self.name = name.strip_emoji if name_changed?
    self.name = username if name.blank?
  end

  def sync_namespace
    unless namespace_without_cache
      ns = Namespace.new(owner_id: id, entity_id: id, kind: 'user', path: username, name:)
      ns.save!(validate: !removed?)
    end

    if saved_change_to_username?
      namespace_without_cache.skip_mailer = true if skip_mailer
      namespace_without_cache.update!(path: username)
      update_column(:email, virtual_email) if virtual_email?
    end

    namespace_without_cache.update!(name:) if saved_change_to_name?
  end

  def confirm_on_password_change
    update_column(:confirmed_at, Time.current) if saved_change_to_encrypted_password?
  end

  def cleanup_namespace
    Gitskiff::AppLogger.info("User #{id} (#{username}) was removed")
    namespace&.destroy
  end

  def process_commit_hooks
    prev_changes = previous_changes

    if transaction_include_any_action?([ :update ])
      if prev_changes.key?('encrypted_password')
        extra_email = emails.pluck(:email).include?(param_email) ? [ email, param_email ] : [ email ]
        EventBus.publish(
          'system.user_password_reset',
          actor:    nil,
          subject:  nil,
          metadata: { 'user_id' => id, 'name' => name, 'emails' => extra_email }
        )
      end
    end
  end
end
