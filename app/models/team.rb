# == Schema Information
#
# Table name: teams
#
#  id                     :bigint(8)        not null, primary key
#  address                :string
#  avatar                 :string
#  complete_name          :string
#  complete_path          :string           not null
#  default_locale         :string(10)
#  description            :string           default("")
#  last_event_date        :datetime
#  message_content        :string
#  name                   :string           not null
#  oauth_scopes           :string
#  path                   :string           not null
#  webhooks_count         :integer          default(50)
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  default_role_id        :integer          default(0)
#  owner_id               :integer          not null
#  ticket_priority_set_id :bigint(8)        not null
#  ticket_state_set_id    :bigint(8)        not null
#
# Indexes
#
#  index_teams_on_complete_path           (complete_path) UNIQUE
#  index_teams_on_owner_id                (owner_id)
#  index_teams_on_path                    (path) UNIQUE
#  index_teams_on_ticket_priority_set_id  (ticket_priority_set_id)
#  index_teams_on_ticket_state_set_id     (ticket_state_set_id)
#
# Foreign Keys
#
#  fk_rails_...  (ticket_priority_set_id => ticket_priority_sets.id)
#  fk_rails_...  (ticket_state_set_id => ticket_state_sets.id)
#
class Team < ActiveRecord::Base
  class CreateUserError < StandardError; end

  self.table_name = 'teams'

  attr_accessor :skip_destroy_notification

  belongs_to :owner, class_name: 'User'
  belongs_to :ticket_priority_set, optional: true
  belongs_to :ticket_state_set, optional: true

  has_one :namespace,
          -> { where(kind: 'team') },
          foreign_key: :entity_id, primary_key: :id,
          class_name: 'Namespace', dependent: :nullify

  # Custom roles only; system roles are shared rows (see #available_roles).
  has_many :team_roles,             dependent: :destroy
  has_many :team_templates,         dependent: :delete_all
  has_many :all_team_members,       dependent: :destroy,
           foreign_key: 'team_id',  class_name: 'TeamMember'
  has_many :team_members,    foreign_key: 'team_id', class_name: 'TeamMember'
  has_many :users,      class_name: 'User', through: :team_members, source: :user
  has_many :all_users,  class_name: 'User', through: :all_team_members, source: :user
  has_many :repos,      foreign_key: 'team_id'
  has_many :kb_documents, dependent: :delete_all
  has_many :wiki_entries,          foreign_key: 'team_id', dependent: :destroy
  has_many :wiki_entry_permissions, foreign_key: 'team_id', dependent: :destroy
  has_many :tickets,              dependent: :destroy
  has_many :sprints,              dependent: :destroy
  has_many :labels
  has_many :attach_files,         dependent: :destroy
  has_many :events,               dependent: :delete_all
  has_many :ticket_state_sets,    dependent: :destroy
  has_many :ticket_states,        through: :ticket_state_sets
  has_many :ticket_priority_sets, dependent: :destroy
  has_many :ticket_priorities,    through: :ticket_priority_sets
  has_many :ticket_types,    dependent: :destroy
  has_many :ticket_types,         -> { order(:serial) },
           class_name: 'TicketType', dependent: :destroy
  has_many :hooks,                class_name: 'WebHook',           dependent: :destroy
  has_many :notify_events,        class_name: 'NotifyEvent',       dependent: :destroy
  has_many :notify_integrations,  class_name: 'NotifyIntegration', dependent: :destroy
  has_many :notify_routes,        through: :notify_integrations
  has_many :pull_requests
  has_many :credentials,  -> { where(target_type: 'Team') }, foreign_key: 'target_id'
  has_many :trigger
  has_many :ticket_views
  has_many :case_modules
  has_many :ticket_fields, through: :ticket_types
  has_many :oauth_applications, foreign_key: 'team_id'

  include Avatarizable

  validates :name,          presence: true, length: { within: 1..35 },
            if: -> { new_record? || name_changed? }
  validates :path,          presence: true, uniqueness: true
  # The mirrored namespace row is saved with its own validations
  # (sync_namespace_path), so a team path keeps to a namespace's rules; a
  # refused one is an error of the team rather than an exception from that row
  validates :path, exclusion: { in: Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS, message: :reserved },
            format: { with: Gitskiff::Regex::NAMESPACE_PATH, message: :invalid_format },
            if: -> { path_changed? }
  validate :namespace_path_free, if: -> { path_changed? }
  validates :complete_path, presence: true, uniqueness: true
  validates :default_locale,
            inclusion: { in: Users::LocaleService::AVAILABLE_LOCALES }, allow_nil: true

  before_save       { self.name &&= name.strip_emoji if name_changed? }
  before_validation :normalize_complete_path
  before_validation :assign_default_ticket_priority_set, on: :create
  before_validation :assign_default_ticket_state_set, on: :create
  after_create      :seed_ticket_state_sets
  before_save       :sync_namespace_path, if: :path_changed?

  def effective_priorities
    set = ticket_priority_set || TicketPrioritySet.find_by(name_i18n_key: TicketPrioritySet::URGENCY_I18N_KEY, team_id: nil)
    return TicketPriority.none unless set

    set.ticket_priorities.order(:level)
  end

  def effective_states
    set = ticket_state_set || ticket_state_sets.system_copies.find_by(name_i18n_key: TicketStateSet::KANBAN_I18N_KEY)
    return TicketState.none unless set

    set.ticket_states.order(:serial)
  end

  # Custom sets always count as active (they exist only for this team, so
  # merely existing means active); this team's own copy of a system preset is
  # active only when its own `enabled` column is true.
  def state_set_active?(set)
    set.custom? || set.enabled?
  end

  # Sets available for a ticket type to bind to: this team's own enabled
  # system preset copies plus all of this team's custom presets.
  def active_state_sets
    ticket_state_sets.custom.or(ticket_state_sets.system_copies.where(enabled: true))
  end

  def priority_label(level, locale = I18n.locale)
    effective_priorities.find { |p| p.level == level }&.display_name(locale) || 'None'
  end

  def get_priority_template
    effective_priorities.each_with_object({}) { |p, h| h[p.level.to_s] = p.display_name }
  end

  alias_method :admin_user, :owner

  def contractor_role
    TeamRole.system(TeamRole::CONTRACTOR)
  end

  # Roles assignable in this team: shared system roles + custom roles.
  def available_roles
    TeamRole.for_team(self)
  end

  def self.search(query)
    where('teams.name LIKE :query', query: "%#{query.strip}%")
  end

  def assign_default_ticket_priority_set
    self.ticket_priority_set ||= TicketPrioritySet.find_by(name_i18n_key: TicketPrioritySet::URGENCY_I18N_KEY, team_id: nil)
  end

  # Points at the global Kanban template for now; seed_ticket_state_sets
  # re-points this to the team's own copy once the team has an id.
  def assign_default_ticket_state_set
    self.ticket_state_set ||= TicketStateSet.system.find_by(name_i18n_key: TicketStateSet::KANBAN_I18N_KEY)
  end

  def create_user(user_params, team_role_id, from_register = false)
    user_params[:team_id] = self.id
    user_params = user_params.merge(force_random_password: true) unless from_register

    user = User.new(user_params, as: :admin)
    Team.transaction do
      user.skip_confirmation_notification!
      if user.save
        user.confirm

        unless from_register
          user.instance_variable_set(:@rest_pwd_obj, { from_team_create: true })
          user.send_reset_password_instructions
        end

        ::TeamMember.create!(
          team_id: self.id,
          user_id: user.id,
          active:  1,
          remark:  user.name,
          role_id: team_role_id
        )
        return user
      else
        raise CreateUserError.new(user.errors.messages.to_s)
      end
    end
  end

  TRANSFER_CODE_KEY = 'key_of_team_transfer_code'

  def generate_transfer_code(source)
    Rails.cache.fetch("Team_#{source}_transfer_code_#{id}", expires_in: 1.hour) do
      Crypt.des_encrypt(TRANSFER_CODE_KEY, "#{source}-#{id}-#{Time.current.to_fs(:date_to_sec_consec)}").upcase
    end
  end

  def self.find_by_transfer_code(code, source)
    origin, team_id, time = Crypt.des_decrypt(TRANSFER_CODE_KEY, code).split('-')
    return [] if origin != source
    return [] if DateTime.parse(time) < Time.current - 1.hour
    [ Team.find_by_id(team_id) ]
  rescue
    []
  end

  def team_users
    @team_users ||= users.to_a
  end

  def member(user)
    user_id = user.is_a?(User) ? user.id : user.to_i
    all_members.find { |m| m.user_id == user_id }
  end

  # Team settings scopes, in flyout-menu order. Each maps to one team_setting
  # permission bit (TeamRoleRule), checked as `<scope>_team_setting`.
  # Member management is not a settings scope: it lives on the members tab
  # and is gated by the member admin bits.
  SETTING_SCOPES = %i[general role ticket_priority ticket_state ticket_type label template webhook cicd].freeze

  # Teams panel admins have the Owner role across teams.
  def setting_scope_allowed?(user, scope)
    return false unless user

    return false if user.blocked?
    return true if user.team_admin?
    return true if scope.to_sym == :cicd && user.id == owner_id && member(user)&.active?

    user.can?(:"#{scope}_team_setting", self)
  end

  # Danger zone (delete / transfer the team): the owner or a Teams panel admin
  # only — never granted through a role, whatever its setting bits
  def danger_zone_allowed?(user)
    return false unless user

    !user.blocked? && (user.team_admin? || user.id == owner_id)
  end

  # Team settings scopes the user may manage.
  def setting_scopes_for(user)
    SETTING_SCOPES.select { |scope| setting_scope_allowed?(user, scope) }
  end

  # Team settings access: any team_setting permission grants the settings tab.
  def manageable_by?(user)
    setting_scopes_for(user).any?
  end

  # Granted per user by a super admin (User::PERMISSIONS[:CREATE_TEAM]);
  # super admins always may.
  def self.creatable_by?(user)
    !!user&.can_create_team?
  end

  def team_repo_ids(public: nil)
    scope = repos
    scope = scope.where(visibility: public) if public.present?
    scope.pluck(:id)
  end

  def all_members
    @all_members ||= team_members.to_a
  end

  def inside_member(user)
    member = member(user)
    member&.role_id == contractor_role&.id ? nil : member
  end

  def has_member?(user)
    inside_member(user).present?
  end

  def has_namespaces?(namespace)
    case namespace.class.name
    when 'Team'
      self.id == namespace.id
    when 'Namespace'
      team_members.exists?(user_id: namespace.owner_id)
    end
  end

  def web_url
    [ Gitskiff.config.gitskiff.url, path ].join('/')
  end

  def default_type
    @default_type ||= ticket_types.first
  end

  def default_team_role
    @default_team_role ||= available_roles.find_by(id: default_role_id)
  end

  def ssh_push_pull?   = true
  def https_push_pull? = true

  def all_web_hooks(scope = 'all')
    case scope
    when 'team'
      WebHook.where(team_id: id, repo_id: nil).order(created_at: :desc)
    when 'repo'
      WebHook.joins(:repo).where(repos: { team_id: id }).where.not(repo_id: nil).order(created_at: :desc)
    else
      WebHook.left_joins(:repo)
             .where('web_hooks.team_id = ? OR repos.team_id = ?', id, id)
             .order(created_at: :desc)
    end
  end

  def repos_by_user(current_user)
    ::Teams::BaseService.new(self, current_user).user_filter_repos
  end

  def admin_repos_by_user(current_user)
    repos.where(id: current_user.admin_team_repo_ids(self))
  end

  def all_ticket_views
    TicketView.where(team_id: [ 0, id ])
  end

  def has_ticket_migrating?
    MigrateTicketSetting.find_by(team_id:, state: MigrateTicketSetting::MIGRATING).present?
  end

  def team_system_application
    oauth_applications.find_by(user_id: 0)
  end

  def team_applications
    oauth_applications.where('user_id > 0')
  end

  def to_param = complete_path
  def team?    = true
  def user?    = false

  private

  def normalize_complete_path
    self.complete_path = path if complete_path.blank?
  end

  # Saved as any namespace is, callbacks included, as a username change saves
  # its user's namespace: the previous path goes into namespace_path_histories
  # (NsPathHistory.record_rename), so the old address of every repository
  # keeps resolving for git — the namespace is found first, the repositories
  # follow from its id — and the repository owners are told. update_columns
  # skipped all of that and left the old address a 404.
  def sync_namespace_path
    namespace&.update!(path:, complete_path:)
  end

  # A namespace address is unique over every namespace, a user's included
  # (Routable), current or former, where the team's own uniqueness checks
  # only see teams; the team's own former paths are left out, so a team may
  # take one back
  def namespace_path_free
    errors.add(:path, :taken) if Namespace.path_taken?(path, namespace_id: namespace&.id)
  end

  # Copies the 3 system state presets (Kanban/Scrum/Linear) into rows owned by
  # this team, each with its own `enabled` flag, so one team can disable a
  # preset without affecting any other team that shares the same template.
  # Also copies each preset's states and re-points ticket_state_set_id at the
  # team's own Kanban copy (assign_default_ticket_state_set only had the
  # template id available before the team existed).
  def seed_ticket_state_sets
    template_id = ticket_state_set_id
    kanban_copy = nil

    TicketStateSet.system.includes(:ticket_states).find_each do |template|
      copy = ticket_state_sets.create!(
        name_i18n_key: template.name_i18n_key,
        is_system: true,
        enabled: template.id == template_id
      )
      template.ticket_states.each do |state|
        copy.ticket_states.create!(
          title: state.title,
          title_i18n_key: state.title_i18n_key,
          phase: state.phase,
          color: state.color,
          icon: state.icon,
          serial: state.serial,
          state_to_any: state.state_to_any,
          is_system: true
        )
      end
      kanban_copy = copy if template.id == template_id
    end

    update_column(:ticket_state_set_id, kanban_copy.id) if kanban_copy
  end
end
