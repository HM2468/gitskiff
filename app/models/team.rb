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

class Team < Namespace
  include ModuleManagement
  include RecentlyVisitedResource
  INDUSTRIES = [
    'E-commerce', 'Gaming', 'Financial Services', 'IT Services / Software',
    'Education / Training', 'Smart Hardware', 'Healthcare', 'Culture / Media',
    'Government / Public Services', 'Traditional Manufacturing', 'Telecommunications', 'Other'
  ].freeze

  class CreateUserError < StandardError; end

  attr_accessor :skip_destroy_notification
  has_many :team_roles, dependent: :destroy
  # SELECT "team_roles".* FROM "team_roles" WHERE "team_roles"."team_id" = 9 ORDER BY "team_roles"."id" ASC LIMIT 1
  # has_one  :outsourced_role, -> { where(ident: TeamRole::OUTSOURCED_MEMBER) }, class_name: 'TeamRole'
  has_many :team_members, -> { where [ 'team_roles.ident != ?', TeamRole::VIEWER ] }, dependent: :destroy, through: :team_roles, foreign_key: 'team_id', class_name: 'TeamMember'
  has_many :member_histories, class_name: 'TeamMemberHistory', dependent: :destroy

  has_many :users, class_name: 'User', through: :team_members
  has_many :all_team_members, dependent: :destroy, foreign_key: 'team_id', class_name: 'TeamMember'
  has_many :all_users, class_name: 'User', through: :all_team_members, source: 'user'
  has_many :viewer_members, -> { where [ 'team_roles.ident = ?', TeamRole::VIEWER ] }, dependent: :destroy, source: :team_members, through: :team_roles, foreign_key: 'team_id', class_name: 'TeamMember'
  has_many :namespaces, foreign_key: 'team_id'
  has_many :repos, foreign_key: 'team_id'
  has_many :codes, foreign_key: 'team_id'
  has_many :wiki_groups, foreign_key: 'team_id', class_name: 'WikiGroup', dependent: :destroy
  has_one  :team_info, dependent: :destroy, foreign_key: :team_id
  has_many :team_invitations, dependent: :destroy, foreign_key: :team_id, class_name: 'TeamInvitation'
  has_many :tickets, dependent: :destroy
  has_many :ticket_recycle_bins, dependent: :destroy
  has_many :repo_statistics, dependent: :destroy, foreign_key: :team_id
  has_many :emergencies, dependent: :destroy
  has_many :securities, dependent: :destroy
  has_many :team_logs, dependent: :destroy
  has_many :labels
  has_many :wiki_infos, dependent: :destroy
  has_many :wiki_sorts, dependent: :destroy
  has_many :attach_files, dependent: :destroy
  has_many :events, dependent: :delete_all
  has_many :user_statistics
  has_many :ticket_states, dependent: :destroy
  has_many :ticket_types, dependent: :delete_all
  has_many :ticket_extras, class_name: 'TicketExtra'
  has_many :project_extras, class_name: 'ProjectExtra', dependent: :destroy
  has_many :ticket_fields, dependent: :destroy
  has_many :project_fields, dependent: :destroy
  has_many :ticket_fields_types_refs

  has_many :hooks, class_name: 'TeamHook', dependent: :delete_all
  has_many :hook_services, -> { where({ service: true }) }, class_name: 'WebHook'
  has_many :milestones, dependent: :destroy
  has_many :projects, dependent: :destroy

  has_many :pull_requests
  has_many :ticket_type_settings, dependent: :delete_all
  has_many :project_ticket_field_refs
  has_many :kanbans
  has_many :kanban_columns
  has_many :doc_nodes, dependent: :destroy
  has_many :doc_directories, dependent: :destroy
  has_many :doc_authorities, dependent: :destroy
  has_many :recipients, class_name: 'TeamRecipient', dependent: :destroy
  has_many :oauth_refs, -> { where([ 'target_type = ?', 'Team' ]) }, foreign_key: 'target_id', dependent: :destroy

  has_many :team_navigates, dependent: :destroy
  has_many :credentials, -> { where(target_type: 'Team') }, foreign_key: 'target_id'
  has_many :custom_header_refs, dependent: :destroy

  has_many :trigger

  has_many :filters

  has_many :case_modules

  has_many :ticket_custom_header_refs, dependent: :delete_all

  has_many :automation_rule_groups, dependent: :destroy
  has_many :automation_rules, dependent: :destroy
  has_many :automation_logs, dependent: :destroy
  has_many :automation_event_logs, dependent: :destroy

  has_many :import_records, dependent: :delete_all
  has_many :custom_fields, -> { where(table_type: 'Team') }, foreign_key: 'table_id'

  extend TeamDefaultRole

  scope :public_only, -> { where(public: PUBLIC) }
  validates :email, presence: true
  validates :name, presence: true, length: { within: 1..35 }, if: -> { new_record? || name_changed? }
  delegate :oauth_scopes, :webhooks_count, :priority_template, :ip_check_type,
           to: :team_info, allow_nil: true

  before_save do
    self.name &&= self.name.strip_emoji if self.name_changed?
  end

  before_destroy do
    groups.each { |group| group.destroy(nil) }
  end

  after_create do
    OauthRef.create(oauth_application_id: Settings.gitskiff['new_team_app_id'], target_type: 'Team', target_id: self.id)
    ::StatsBoard.init_stats_boards(self, owner_id)
  end

  after_destroy do
    # users.update_all(team_id: 0)
    namespaces.update_all(team_id: 0)
  end

  GRAY_TEAM_IDS = [ 1, 2095951 ]

  REPO_TRANSFER_TEAM = 1
  GROUP_TRANSFER_TEAM = 2
  GROUP_UPGRADE_TEAM = 3
  PUBLIC = 1


  IS_MEMBER_CACHE_KEY = 'is_member:'
  ADMIN_TEAMS_LIST_KEY = 'admin_teams_list_key'
  SPACE_CACHE_KEY = 'ent_repo_size_sum:'
  REPO_SIZE_FLUSH_TIME_KEY = 'repo_size_flush_time'

  OPENHARMONY_ID = 6511493
  OPEN_HARMONY_MASTER_STORAGES = 'h01-praefect-pub-gitskiff'
  OPEN_HARMONY_FORK_STORAGES = '192.168.3.125'

  FREE_LEVEL_PROJECT_LIMIT = 10
  REPO_SIZE_FLUSH_TIME = 10

  def get_priority_template
    Ticket.const_get("PRIORITY_OPTION_#{self.priority_template}") rescue {}
  end

  def human_name
    name
  end

  def outsourced_role
    TeamRole.find_by(ident: TeamRole::OUTSOURCED_MEMBER, team_id: id, system_default: true)
  end

  def viewer_role
    TeamRole.find_by(ident: TeamRole::VIEWER, team_id: id, system_default: true)
  end

  def last_interview
    team_interviews.last
  end

  def admin_user
    self.owner
  end

  def self.search(query)
    where('namespaces.email LIKE :query OR namespaces.name LIKE :query', query: "%#{query.strip}%")
  end

  def open_application?
    self.team_info.open_application
  end

  def create_user(user_params, team_role_id, from_register = false)
    if self.left_member_count <= 0
      error = 'The number of members exceeds the limit, please upgrade to Gitskiff Pro Core/Plus/Elite.'

      raise ActiveRecord::Rollback, error
    end

    user_params[:team_id] = self.id
    user_params[:inviter_id] ||= self.owner_id
    user_params[:from] ||= 'Team'
    user_params = user_params.merge(force_random_password: true) unless from_register

    user = User.new(user_params, as: :admin)
    Team.transaction do
      user.skip_confirmation_notification!
      if user.save
        user.update(inviter_id: user.id) if from_register
        self.update(email: user.email)

        user.confirm

        if !from_register
          user.instance_variable_set(:@rest_pwd_obj, { from_team_create: true })
          user.send_reset_password_instructions
        end

        ::TeamMember.create!(
          team_id: self.id,
          user_id: user.id,
          access_level: 10,
          active: 1,
          invite_user_id: user.inviter_id,
          remark: user.name,
          role_id: team_role_id
        )
        TeamLog.add_log(user.inviter, user, self, TeamLog::CREATE, user.name) rescue nil
        ResourceStatistic.resource_statistics_add(self.id, 'user')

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

  def used_space
    @used_space_g ||= Rails.cache.fetch(repo_size_key, expires_in: 1.days) do
      Repo.where(team_id: self.id).joins('inner join repo_infos use index(index_repo_infos_on_repo_id_and_repo_size) on repos.id = repo_infos.repo_id').sum('repo_infos.repo_size').to_f / 1024
    end
  end

  def used_space_no_cache
    Rails.cache.delete(repo_size_key)
    used_space
  end

  def left_attach_space_human
    'unlimited'
  end

  def used_space_human
    used_space < 1 ? "#{(used_space * 1024).round(2)} M" : "#{used_space.round(2)} G"
  end

  def repo_size_key
    "#{SPACE_CACHE_KEY}#{id}"
  end

  def repo_size_flush_limit_key
    "#{REPO_SIZE_FLUSH_TIME_KEY}#{id}#{Time.now.to_date}"
  end

  def free_space
    Float::INFINITY
  end

  def attach_space
    attach_files.sum(:size)
  end

  DES_KEY = 'key_of_team_transfer_code'

  def generate_transfer_code(source, project_id = nil)
    Rails.cache.fetch("Team_#{source}_transfer_code_#{id}_project_#{project_id}", expires_in:  1.hour) do
      time = Time.now.to_s(:date_to_sec_consec)
      Crypt.des_encrypt(DES_KEY, "#{source}-#{id}-#{time}-#{project_id}").upcase
    end
  end

  def self.find_by_transfer_code(code, source)
    begin
      origin, team_id, time, project_id= Crypt.des_decrypt(DES_KEY, code).split('-')
      return [] if origin != source
      time = DateTime.parse(time)
      return [] if time < Time.now - 1.hour
      team = Team.find_by_id(team_id)
      project = team.projects.find_by_id(project_id) if project_id.present?
      [ team, project ]
    rescue
      []
    end
  end

  def team_id
    self.id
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
    begin
      retries ||= 0
      user_ids = ent_member_ids_set.map { |set| set[1] }
      User.find(user_ids)
    rescue ActiveRecord::RecordNotFound
      TeamMember.expire_member_ids_set_cache(id)
      @ent_member_ids_set = nil
      retry if (retries += 1) < 2
    end
  end

  def member(user)
    begin
      retries ||= 0
      user_id = user.is_a?(User)? user.id : user.to_i
      ids_set = ent_member_ids_set.find { |id_set| id_set[1] == user_id }
      return unless ids_set
      TeamMember.find(ids_set[0])
    rescue ActiveRecord::RecordNotFound
      TeamMember.expire_member_ids_set_cache(id)
      @ent_member_ids_set = nil
      retry if (retries += 1) < 2
    end
  end

  #

  def repo_ids_cache_key
    "repo_ids_cache_eid_#{self.id}"
  end

  def repo_ids_with_cache(public: nil)
    @repo_ids_with_cache_obj ||= {}
    @repo_ids_with_cache_obj[public] ||= begin
      repo_ids_hash = Rails.cache.fetch(repo_ids_cache_key, expires_in: 1.day) do
        repos = Repo.where(team_id: self.id).select(:visibility, :id).group_by { |p| p.visibility }

        repos.each do |k, v|
          repos[k] = v.map(&:id)
        end

        repos
      end

      if public.nil?
        repo_ids_hash.values.flatten
      else
        repo_ids_hash[public] || []
      end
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
    rescue => ex
      TeamMember.expire_member_ids_set_cache(id)
      @ent_member_ids_set = nil
      retry if (retries += 1) < 2
    end
  end

  def inside_member(user)
    member = member(user)
    member&.role_id == viewer_role&.id ? nil : member
  end

  # fixme
  def has_member?(user)
    inside_member(user).present?
  end

  def team
    self
  end

  def admin_title
    title
  end

  def has_namespaces?(namespace)
    case namespace.class.name
    when 'Team'
      self.id == namespace.id
    when 'Namespace'
      team_members.exists?(user_id: namespace.owner_id)
    end
  end

  def securities_with_cache
    Security.cache_with(self)
  end

  def password_overdue?(user)
    security = securities_with_cache.find { |s| s.security_type == Security::SECURITY_TYPE[:forbidden][:pwd_overdue] }
    return false if security.blank? || !user.in_the_team?(self)
    time = user.confirmed_at || Time.now
    time = time > self.created_at ? time : self.created_at
    months = (Time.now.year * 12 + Time.now.month) - (time.year * 12 + time.month)
    months > security.frequency
  end

  def web_url
    [ Gitskiff.config.gitskiff.url, path ].join('/')
  end

  def is_admin?(user)
    member(user)&.is_admin?
  end

  def default_type
    @default_type ||= self.ticket_types.order(:serial).first
  end

  def default_team_role
    @default_team_role ||= team_roles.find_by_id(team_info.default_role_id)
  end

  def push_pull_security_settings
    @push_pull_security_settings ||= securities_with_cache.select { |s| Security::SECURITY_TYPE[:pull_push].values.include?(s.security_type) }
  end

  def push_pull_security_types
    @security_type ||= push_pull_security_settings.map(&:security_type)
  end

  def ssh_push_pull?
    push_pull_security_types.size.zero? || push_pull_security_types.include?(Security::SECURITY_TYPE[:pull_push][:ssh])
  end

  def https_push_pull?
    push_pull_security_types.size.zero? || push_pull_security_types.include?(Security::SECURITY_TYPE[:pull_push][:https])
  end

  def zip_push_pull?
    push_pull_security_types.include?(Security::SECURITY_TYPE[:pull_push][:zip])
  end

  def lfs_space_catch_key
    "team_#{id}_lfs_space_catch_key"
  end

  def all_web_hook_types
    %w[repo project team]
  end

  def all_web_hooks(scope = 'all')
    case scope
    when 'team'
      hooks.order('created_at DESC')
    when 'repo'
      WebHook.joins("INNER JOIN repos p ON \"web_hooks\".repo_id = p.id WHERE p.team_id = #{id} AND \"web_hooks\".type = 'RepoHook'").order('created_at DESC')
    when 'project'
      WebHook.where(team_id: id, type: :ProjectHook).order('created_at DESC')
    else
      query = [
        WebHook.where(team_id: id, type: [ :TeamHook, :ProjectHook ]).to_sql,
        WebHook.joins("INNER JOIN repos p ON \"web_hooks\".repo_id = p.id WHERE p.team_id = #{id} AND \"web_hooks\".type = 'RepoHook'").to_sql
      ].join(' UNION ').concat('ORDER BY created_at DESC')
      WebHook.from("(#{query}) as web_hooks")
    end
  end

  def milestones_by_user(current_user)
    repo_ids = ::Teams::TeamService.new(self, current_user).user_filter_repo_ids
    return milestones if repo_ids.nil?

    project_ids = current_user.projects.where(team_id: id).pluck(:id) << 0

    milestones.joins('left join "repo_milestone_refs" on "milestones".id = "repo_milestone_refs".milestone_id')
      .where("\"milestones\".author_id = :uid or \"milestones\".assignee_id = :uid or
              \"repo_milestone_refs\".repo_id in (:repo_ids) or \"repo_milestone_refs\".repo_id is null",
             uid: current_user.id, repo_ids:)
      .where(project_id: project_ids).uniq.active
  end

  def projects_by_user(current_user)
    if current_user.can?(:global_read_project, self)
      projects
    else
      current_user.projects.where(team_id: id)
    end
  end

  def projects_array_with_user(current_user)
    # admin_projects = projects.where(assignee_id: current_user.id).order('id desc')
    # create_projects = projects.where(author_id: current_user.id).order('id desc')
    participation_projects = current_user.projects.where(team_id: id).default_order(current_user)
    team_projects = current_user.can?(:global_read_project, self) ? projects.order('id desc') : []
    (participation_projects + team_projects).uniq
  end

  def repos_by_user(current_user)
    ::Teams::TeamService.new(self, current_user).user_filter_repos
  end

  def admin_repos_by_user(current_user)
    repos.where(id: current_user.admin_team_repo_ids(self))
  end

  def can_bulk_gc_repos?
    !!!Rails.cache.fetch(bulk_gc_repos_progress_key) && !!!Rails.cache.fetch(used_space_refresh_progress_key)
  end

  def bulk_gc_repos_progress_key
    "teams_#{id}_bulk_gc_repos_progress_key"
  end

  def bulk_gc_repos_progress
    rest_count = Rails.cache.hlen(bulk_gc_repos_progress_key).to_i
    total_count = Rails.cache.hget(bulk_gc_repos_progress_key, 0).to_i
    bulk_gc_progess = rest_count > 0 ? [ total_count - rest_count + 1, total_count ] : [ 0, 0 ]
    [ bulk_gc_progess, used_space_refresh_progress ].transpose.map(&:sum)
  end

  def bulk_gc_repos
    if can_bulk_gc_repos?

      generate_repos_keys = lambda do |repos_list|
        repos_list
          .map(&:id)
          .flat_map { |id| [ id, true ] }
          .+([ 0, repos_list.length ])
      end

      pending_repos = self.repos.includes(:repo_info)

      pending_gc_repos = pending_repos[true] || []

      pending_refresh_repos = pending_repos[false] || []

      Rails.cache.hmset(bulk_gc_repos_progress_key, generate_repos_keys.(pending_gc_repos))
      Rails.cache.expire(bulk_gc_repos_progress_key, 60 * 60 * 24) # 1 day

      Rails.cache.hmset(used_space_refresh_progress_key, generate_repos_keys.(pending_refresh_repos))
      Rails.cache.expire(used_space_refresh_progress_key, 60 * 60 * 24) # 1 day

      pending_gc_repos.each(&:async_git_gc)
      pending_refresh_repos.each(&:repo_size_refresh)
    end
  end

  def bulk_gcing_repos?
    return false unless !!Rails.cache.fetch(bulk_gc_repos_progress_key) || !!Rails.cache.fetch(used_space_refresh_progress_key)
    finished, total = bulk_gc_repos_progress
    finished < total
  end

  def bulk_gced_repos?
    return false unless !!Rails.cache.fetch(bulk_gc_repos_progress_key) || !!Rails.cache.fetch(used_space_refresh_progress_key)
    finished, total = bulk_gc_repos_progress
    finished == total
  end

  def refresh_used_space
    if can_refresh_used_space?
      key_value_array = repo_ids.flat_map { |repo_id| [ repo_id, true ] }
      key_value_array += [ 0, repo_ids.length ]
      Rails.cache.hmset(used_space_refresh_progress_key, key_value_array)
      Rails.cache.expire(used_space_refresh_progress_key, 60 * 60 * 24) # 1 day
      repos.each(&:repo_size_refresh)
    end
    used_space_refresh_progress
  end

  def can_refresh_used_space?
    !!!Rails.cache.fetch(used_space_refresh_progress_key)
  end

  def used_space_refreshing?
    return false unless !!Rails.cache.fetch(used_space_refresh_progress_key)
    finished, total = used_space_refresh_progress
    finished < total
  end

  def used_space_refreshed?
    return false unless !!Rails.cache.fetch(used_space_refresh_progress_key)
    finished, total = used_space_refresh_progress
    finished == total
  end

  def used_space_refresh_progress
    length = Rails.cache.hlen(used_space_refresh_progress_key).to_i
    total_count = Rails.cache.hget(used_space_refresh_progress_key, 0).to_i
    return [ 0, 0 ] if 0 == length
    [ total_count - length + 1, total_count ]
  end

  def used_space_refresh_progress_key
    "teams_#{id}_used_space_refresh_progress_key"
  end

  def used_space_refreshed(repo_id)
    Rails.cache.hdel(used_space_refresh_progress_key, repo_id)
  end

  def bulk_gc_repo_finshed(repo_id)
    Rails.cache.hdel(bulk_gc_repos_progress_key, repo_id)
  end

  def limit_remote_operation?
    # @limit_remote_operation ||= securities.exists_limit_remote_operation_setting?
    @limit_remote_operation ||= securities_with_cache.find { |s| s.security_type == Security::SECURITY_TYPE[:forbidden][:remote_login] }.present?
  end

  def verified_ip?(user)
    return true unless user
    return true if admin_check(user)

    legal_ip?(user.login_ip_first)
  end

  # Override By Premium
  def admin_check(user)
    !!is_admin?(user) || user.is_admin?
  end


  def legal_ip?(login_ip_first)
    return true unless limit_remote_operation?

    !login_in_unexpected_region?(login_ip_first)
  end


  def all_filters
    Filter.where(team_id: [ 0, self.id ])
  end

  def has_ticket_migrating?
    MigrateTicketSetting.find_by(team_id:, state: MigrateTicketSetting::MIGRATING).present?
  end

  def default_nav_setting
    TeamNavigate::DEFAULTS
  end

  def change_project_category_progress_cache
    Rails.cache.read(Project.change_category_cache_key(id))
  end

  def renew_price_for_admin
    0
  end

  def team_system_application
    oauth_applications.find_by(user_id: 0)
  end

  def team_applications
    oauth_applications.where('user_id > 0')
  end

  def other_modules
    team_modules = []
    team_modules << 'team_access_token' if is_unlimited?
    team_modules
  end

  private

  def login_in_expected_region?(login_ip_first)
    return true if login_ip_first.blank?
    expected_ips = team.recipients.where(recipient_type: TeamRecipient::IP).pluck(:content)
    expected_ip_region?(login_ip_first, expected_ips) if expected_ips.present?
  end

  def login_in_unexpected_region?(login_ip_first)
    return false if login_ip_first.blank?
    unexpected_ips = team.recipients.where(recipient_type: TeamRecipient::BLACK_IP).pluck(:content)
    unexpected_ips.present? ? unexpected_ip_region?(login_ip_first, unexpected_ips) : false
  end

  def expected_ip_region?(login_ip_first, expected_ips)
    login_ip_first_object = get_ip_object(login_ip_first)
    return true unless login_ip_first_object

    [ '127.0.0.1', '192.168.0.0/16' ].each do |ip|
      return true if (get_ip_object(ip, 'Net').contains(login_ip_first_object) rescue nil)
    end

    expected_ips.each do |ip|
      ip = ip.strip
      expected = get_ip_object(ip, 'Net')
      return true if expected && (expected.contains(login_ip_first_object) rescue nil)
    end

    false
  end

  def unexpected_ip_region?(login_ip_first, unexpected_ips)
    login_ip_first_object = get_ip_object(login_ip_first)
    return false unless login_ip_first_object

    [ '127.0.0.1', '192.168.0.0/16' ].each do |ip|
      return false if (get_ip_object(ip, 'Net').contains(login_ip_first_object) rescue nil)
    end

    unexpected_ips.each do |ip|
      ip = ip.strip
      unexpected = get_ip_object(ip, 'Net')
      return true if unexpected && (unexpected.contains(login_ip_first_object) rescue nil)
    end

    false
  end

  def get_ip_object(ip, type = '')
    return nil if ip.blank?
    v = NetAddr.const_get("IPv4#{type}").parse(ip) rescue nil
    v || begin
           NetAddr.const_get("IPv6#{type}").parse(ip)
         rescue => e
           Gitskiff::AppLogger.error "SecurityService.get_ip_object #{ip} parse error: #{e.message}" if '' == type
           nil
         end
  end
end
