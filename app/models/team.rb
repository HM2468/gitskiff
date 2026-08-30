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

  has_many :team_roles,             dependent: :destroy
  has_many :all_team_members,       dependent: :destroy,
           foreign_key: 'team_id',  class_name: 'TeamMember'
  has_many :team_members,    foreign_key: 'team_id', class_name: 'TeamMember'
  has_many :contractor_members,
           -> { where('team_roles.ident = ?', TeamRole::CONTRACTOR) },
           source: :team_members, through: :team_roles,
           foreign_key: 'team_id', class_name: 'TeamMember'
  has_many :users,      class_name: 'User', through: :team_members, source: :user
  has_many :all_users,  class_name: 'User', through: :all_team_members, source: :user
  has_many :repos,      foreign_key: 'team_id'
  has_one  :knowledge_base, foreign_key: 'team_id'
  has_many :wiki_spaces,    foreign_key: 'team_id', dependent: :destroy
  has_many :wiki_entries,   foreign_key: 'team_id', dependent: :destroy
  has_many :wiki_entry_permissions, foreign_key: 'team_id', dependent: :destroy
  has_many :tickets,              dependent: :destroy
  has_many :sprints,              dependent: :destroy
  has_many :repo_statistics,      dependent: :destroy, foreign_key: :team_id
  has_many :labels
  has_many :attach_files,         dependent: :destroy
  has_many :events,               dependent: :delete_all
  has_many :user_statistics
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
  has_many :kanbans
  has_many :kanban_columns
  has_many :credentials,  -> { where(target_type: 'Team') }, foreign_key: 'target_id'
  has_many :trigger
  has_many :ticket_views
  has_many :case_modules
  has_many :rule_groups,   class_name: 'RuleGroup',   dependent: :destroy
  has_many :rules,         class_name: 'Rule',        dependent: :destroy
  has_many :rule_runs,     class_name: 'RuleRun',     dependent: :destroy
  has_many :rule_triggers, class_name: 'RuleTrigger', dependent: :destroy
  has_many :ticket_fields, through: :ticket_types
  has_many :oauth_applications, foreign_key: 'team_id'

  extend TeamBuiltinRoles
  include Avatarizable

  validates :name,          presence: true, length: { within: 1..35 },
            if: -> { new_record? || name_changed? }
  validates :path,          presence: true, uniqueness: true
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
    TeamRole.find_by(ident: TeamRole::CONTRACTOR, team_id: id, system_default: true)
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

  def find_member_in_cached(user_id: nil, member_id: nil)
    @team_members_with_cached ||= team_members_with_cache.group_by(&:user_id)
    @team_members_with_cached[user_id]&.first
  end

  TRANSFER_CODE_KEY = 'key_of_team_transfer_code'

  def generate_transfer_code(source)
    Rails.cache.fetch("Team_#{source}_transfer_code_#{id}", expires_in: 1.hour) do
      Crypt.des_encrypt(TRANSFER_CODE_KEY, "#{source}-#{id}-#{Time.now.to_s(:date_to_sec_consec)}").upcase
    end
  end

  def self.find_by_transfer_code(code, source)
    origin, team_id, time = Crypt.des_decrypt(TRANSFER_CODE_KEY, code).split('-')
    return [] if origin != source
    return [] if DateTime.parse(time) < Time.now - 1.hour
    [ Team.find_by_id(team_id) ]
  rescue
    []
  end

  def ent_member_ids_set
    @ent_member_ids_set ||= TeamMember.member_ids_set_with_cache(id)
  end

  def pull_requests_count_cache_key
    "pull_requests_count_with_team_#{id}"
  end

  def pull_requests_count_with_cache
    @pull_requests_total_count ||= Rails.cache.fetch(pull_requests_count_cache_key) do
      self.pull_requests.size
    end
  end

  def expire_pull_request_count_cache
    Rails.cache.delete pull_requests_count_cache_key
    @pull_requests_total_count = nil
  end

  def users_with_cache
    retries ||= 0
    User.find(ent_member_ids_set.map { |set| set[1] })
  rescue ActiveRecord::RecordNotFound
    TeamMember.expire_member_ids_set_cache(id)
    @ent_member_ids_set = nil
    retry if (retries += 1) < 2
  end

  def member(user)
    retries ||= 0
    user_id = user.is_a?(User) ? user.id : user.to_i
    ids_set = ent_member_ids_set.find { |id_set| id_set[1] == user_id }
    return unless ids_set
    TeamMember.find(ids_set[0])
  rescue ActiveRecord::RecordNotFound
    TeamMember.expire_member_ids_set_cache(id)
    @ent_member_ids_set = nil
    retry if (retries += 1) < 2
  end

  def repo_ids_cache_key
    "repo_ids_cache_eid_#{self.id}"
  end

  def repo_ids_with_cache(public: nil)
    @repo_ids_with_cache_obj ||= {}
    @repo_ids_with_cache_obj[public] ||= begin
      repo_ids_hash = Rails.cache.fetch(repo_ids_cache_key, expires_in: 1.day) do
        Repo.where(team_id: id).select(:visibility, :id)
            .group_by(&:visibility)
            .transform_values { |repos| repos.map(&:id) }
      end
      public.nil? ? repo_ids_hash.values.flatten : (repo_ids_hash[public] || [])
    end
  end

  def repos_with_cache(public: nil)
    @repos_with_cache_obj ||= {}
    @repos_with_cache_obj[public] ||= begin
      retries ||= 0
      Repo.find(repo_ids_with_cache(public:))
    rescue
      Repo.expire_ids_cache_for_team(team_id: id)
      retry if (retries += 1) < 2
      []
    end
  end

  def expire_repo_ids_cache
    Rails.cache.delete(repo_ids_cache_key)
  end

  def team_members_with_cache
    @team_members_with_cache_obj ||= begin
      retries ||= 0
      TeamMember.find(ent_member_ids_set.map(&:first))
    rescue ActiveRecord::RecordNotFound
      TeamMember.expire_member_ids_set_cache(id)
      @ent_member_ids_set = nil
      retry if (retries += 1) < 2
    end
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
    @default_team_role ||= team_roles.find_by(id: default_role_id)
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

  def sync_namespace_path
    namespace&.update_columns(path:, complete_path:)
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
