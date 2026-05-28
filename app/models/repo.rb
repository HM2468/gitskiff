# encoding: utf-8

# == Schema Information
#
# Table name: repos(Repositories)
#
#  id                    :integer          not null, primary key
#  bits                  :integer          default(0), not null
#  block                 :string(255)
#  can_comment           :boolean          default(TRUE)
#  can_hook              :boolean          default(FALSE)
#  can_send_email        :boolean          default(TRUE)
#  come_from             :string(191)
#  default_branch        :string(191)
#  description           :text
#  disk_path             :string(540)
#  forbid_force_push     :boolean          default(FALSE)
#  forbid_force_sync     :boolean          default(FALSE)
#  fork_enabled          :boolean          default(TRUE), not null
#  forks_count           :integer          default(0)
#  homepage              :string(191)
#  hook_password         :string(255)
#  hook_result           :string(255)
#  hook_url              :string(255)
#  import_url            :string(191)      default("")
#  lang_stats            :text
#  last_activity_at      :datetime
#  last_push_at          :datetime
#  level                 :integer          default(0)
#  name                  :string(191)
#  name_new              :string(191)
#  origin_url            :string(255)
#  path                  :string(191)
#  path_new              :string(191)
#  pull_requests_enabled :boolean          default(TRUE), not null
#  stars_count           :integer          default(0)
#  status                :string
#  storages              :string(255)
#  template_enabled      :boolean          default(FALSE), not null
#  ticket_comment        :boolean          default(FALSE)
#  tickets_enabled       :boolean          default(TRUE), not null
#  tickets_tracker       :string(191)      default(NULL), not null
#  visibility            :string(16)       default("public"), not null
#  watches_count         :integer          default(0)
#  wiki_enabled          :boolean          default(TRUE), not null
#  created_at            :datetime
#  updated_at            :datetime
#  category_id           :integer          default(0)
#  creator_id            :integer
#  domain_id             :integer          default(1)
#  lang_id               :integer          default(0)
#  namespace_id          :integer
#  parent_id             :integer          default(0), not null
#  pool_repository_id    :bigint(8)
#  root_id               :integer
#  setting_template_id   :integer
#  team_id               :integer          default(0), not null
#  template_id           :integer
#  tickets_tracker_id    :string(191)
#
# Indexes
#
#  index_repos_on_bits                                       (bits)
#  index_repos_on_created_at_and_parent_id                   (created_at,parent_id)
#  index_repos_on_creator_id                                 (creator_id)
#  index_repos_on_disk_path                                  (disk_path)
#  index_repos_on_import_url                                 (import_url)
#  index_repos_on_namespace_id                               (namespace_id)
#  index_repos_on_namespace_id_and_created_at                (namespace_id,created_at)
#  index_repos_on_namespace_id_and_name_new                  (namespace_id,name_new) UNIQUE
#  index_repos_on_namespace_id_and_path_new                  (namespace_id,path_new) UNIQUE
#  index_repos_on_parent_id_and_created_at                   (parent_id,created_at)
#  index_repos_on_parent_id_and_visibility_and_last_push_at  (parent_id,visibility,last_push_at)
#  index_repos_on_parent_id_and_visibility_and_stars_count   (parent_id,visibility,stars_count)
#  index_repos_on_parent_public_lang_push                    (parent_id,visibility,lang_id,last_push_at)
#  index_repos_on_parent_public_lang_stars                   (parent_id,visibility,lang_id,stars_count)
#  index_repos_on_path_and_namespace_id                      (path,namespace_id) UNIQUE
#  index_repos_on_pool_repository_id                         (pool_repository_id)
#  index_repos_on_root_id_and_created_at                     (root_id,created_at)
#  index_repos_on_team_id                                    (team_id)
#

class Repo < ActiveRecord::Base
  serialize :lang_stats, coder: LangStatsCoder

  extend Enumerize
  extend Gitskiff::PathAdapter
  include Gitskiff::PathAdapter
  include RepoUrl
  include StoragesAndDiskPath
  include SetTags

  include CacheModel
  include RepoProjectStatus
  include Gitskiff::Utils::StrongMemoize
  include Gitskiff::Routes.url_helpers
  include PunditCan
  include HasPushConfig
  include RepoCounterCache
  include Bitfields
  include NamespaceRoutable
  include RecentlyVisitedResource

  # Functional concern modules
  include RepoGitRepository
  include RepoBranches
  include RepoFork
  include RepoMembership
  include RepoBlock
  include RepoImport
  include RepoSizeStats
  include RepoGitGc
  include RepoToken
  include RepoPathNamespace
  include RepoTemplates
  include RepoReviewRules
  include RepoReadonlyItems
  include RepoAccessLog
  include RepoDeployKeys
  include RepoLifecycleCallbacks

  USE_TEAM_TEMPLATE = '1'
  USE_REPO_TEMPLATE = '2'

  bitfield :bits, 2 ** 0 => :visible, 2 ** 1 => :reviewing, 2 ** 2 => :cla_enabled,
                  2 ** 3 => :cla_must_sign, 2 ** 4 => :merge_disabled, 2 ** 5 => :squash_disabled, 2 ** 6 => :rebase_disabled,
                  2 ** 7 => :readonly_ticket, 2 ** 8 => :readonly_pull_request, 2 ** 9 => :use_team_template, 2 ** 10 => :use_repo_template

  attr_accessor :stared, :watched, :relation, :namespace_path, :operator, :request, :action
  attr_accessor :oauth2_import_url, :skip_path_format, :transfer_skip_validate

  attr_accessor :ban_blocked_notify, :destroyed_without

  attr_accessor :model, :new_way

  # Relations
  belongs_to :creator, foreign_key: 'creator_id', class_name: 'User'
  belongs_to :namespace
  belongs_to :parent, class_name: 'Repo'
  belongs_to :root, class_name: 'Repo'
  belongs_to :template, class_name: :Repo
  belongs_to :team, class_name: 'Team'
  belongs_to :lang, foreign_key: 'lang_id', class_name: 'RepoTag'
  belongs_to :pool_repository

  # service
  has_many :services, -> { where({ service: true }) }, class_name: 'WebHook'
  has_one :repo_public_application, dependent: :destroy
  has_one :wiki_info, foreign_key: 'repo_id', dependent: :destroy
  has_one :last_event, -> { order('events.created_at DESC') }, class_name: 'Event', foreign_key: 'repo_id'
  has_many :releases, dependent: :destroy
  has_many :users_repos, dependent: :destroy
  has_many :pinned_users_repos, dependent: :destroy
  has_many :events
  has_many :repo_statistics, dependent: :destroy
  has_many :user_statistics, dependent: :destroy
  has_many :pull_requests, dependent: :destroy
  has_many :pulled_requests, foreign_key: 'source_repo', class_name: 'PullRequest'
  has_many :tickets
  has_many :repo_milestone_refs
  has_many :milestones, through: :repo_milestone_refs
  has_many :notes, dependent: :destroy
  has_many :snippets, dependent: :destroy

  has_many :hooks, dependent: :delete_all, class_name: 'RepoHook'
  has_many :protected_branches, dependent: :destroy
  has_many :really_protected_branches, -> { really_protected }, class_name: :ProtectedBranch

  has_many :users, through: :users_repos
  has_many :children, foreign_key: 'parent_id', class_name: 'Repo'
  has_many :template_based_repo, foreign_key: :template_id, class_name: :Repo
  has_many :descendants, foreign_key: 'root_id', class_name: 'Repo'
  has_many :stars, dependent: :delete_all
  has_many :repo_tag_refs, dependent: :destroy
  has_many :repo_tags, through: :repo_tag_refs, class_name: 'RepoTag'
  has_many :repo_label_refs, dependent: :destroy
  has_many :repo_labels, through: :repo_label_refs, class_name: 'RepoLabel'
  has_many :repo_category_refs, dependent: :destroy
  has_many :repo_category_tags_without_cache, through: :repo_category_refs, class_name: 'RepoTag', source: :repo_tag
  has_many :watches, dependent: :delete_all
  has_many :deploy_keys_repos, dependent: :destroy
  has_many :deploy_keys, through: :deploy_keys_repos
  has_many :enabled_deploy_keys, -> { where('"deploy_keys_repos".enabled = 1') }, through: :deploy_keys_repos, source: :deploy_key
  has_many :gpg_signatures, dependent: :delete_all
  has_many :labels, dependent: :destroy
  has_many :attach_files, foreign_key: 'repo_id', dependent: :destroy
  has_many :wiki_logs, foreign_key: 'repo_id', dependent: :destroy
  has_many :transfer_confirms, -> { where({ target_type: 'Repo' }) }, foreign_key: 'target_id', dependent: :destroy
  has_one :repo_info, dependent: :destroy, class_name: 'RepoInfo'
  has_many :backups, dependent: :destroy
  has_many :member_applications, as: :destination, dependent: :delete_all
  has_many :repo_contributions, dependent: :delete_all
  has_many :project_repo_refs, dependent: :destroy
  has_many :projects, through: :project_repo_refs
  has_many :readonly_items, dependent: :destroy
  has_many :protection_rules, dependent: :destroy
  has_many :pull_request_reviews, dependent: :destroy
  has_many :pull_request_assigns

  has_many :path_histories, class_name: 'ResourcePathHistories::RepoPathHistory'

  has_many :pr_review_rules, dependent: :destroy
  has_many :repo_pr_assigns
  has_one :latest_release, -> { order(:release_type).order(id: :desc) },
          class_name: 'Release', foreign_key: :repo_id, dependent: :destroy

  has_one :repo_pr_statistic, dependent: :destroy

  has_many :branches, dependent: :destroy

  has_many :branch_push_rules, dependent: :delete_all

  delegate :name, to: :owner, allow_nil: true, prefix: true
  delegate :name, to: :lang, allow_nil: true, prefix: true
  delegate :name, to: :namespace, allow_nil: true, prefix: true
  delegate :online_edit_enabled, :online_edit_enabled?, to: :repo_info, allow_nil: true
  delegate :pr_merge_default_option, to: :repo_info, allow_nil: true
  delegate :forbid_md_catalog, :forbid_md_catalog?, :forbid_md_catalog=, to: :repo_info, allow_nil: true
  delegate :pr_make_ticket_complete, :pr_make_ticket_complete?, to: :repo_info, allow_nil: true
  delegate :webhooks_count, to: :repo_info, allow_nil: true

  # Validations
  validates :creator, presence: true
  validates :description, length: { maximum: 2000 }
  validates :homepage, length: { maximum: 191 },
            format: { with: Gitskiff::Regex.http_url_ip_regex,
                      message: 'Homepage format is incorrect, please enter a valid http link' }, if: :homepage_changed?
  validates :name, presence: true, length: { within: 2..191 },
            format: { with: Gitskiff::Regex.repo_name_regex,
                      message: 'The repository name can only contain letters, numbers, underscores (_), hyphens (-), periods (.), and plus signs (+). It must start with a letter, number, or period (.), and cannot end with an underscore/hyphen. The length should be between 2 and 191 characters.' },
            if: -> { name_changed? || namespace_id_changed? || new_record? }
  validates :path, presence: true
  validates :tickets_enabled, :pull_requests_enabled, :wiki_enabled, :fork_enabled, inclusion: { in: [ true, false ] }
  validates :tickets_tracker_id, length: { maximum: 255 }

  validates_uniqueness_of :name, scope: :namespace_id, if: -> { name_changed? || namespace_id_changed? }
  validates_uniqueness_of :path, scope: :namespace_id, if: -> { path_changed? || namespace_id_changed? }

  validates :import_url, allow_blank: true,
            url: {
              format: URI.regexp(%w[http https git]),
              allow_forbidden_host: false,
              allow_internal: true
            }, length: { maximum: 191 },
            if: -> { import_url_changed? }

  validate :check_limit, :repo_path_validate, on: :create
  validate :repo_path_validate, if: -> { path_changed? }
  validate :repo_path_new_validate, if: -> { path_new_changed? }
  validate :filter_repo_path
  validate :public_validate

  before_validation :sync_name_new, if: :name_changed?
  before_validation :sync_path_new, if: :path_changed?
  before_save :on_repo_before_save
  after_create :on_repo_after_create
  after_update :on_repo_after_update
  after_destroy :on_repo_after_destroy
  after_commit :on_repo_commit
  before_update :check_ban_change_private, if: -> { visibility_changed? }

  validate :check_empty_repo, if: -> { visibility_changed? && visibility_public? && !new_record? }

  # Scopes
  scope :recent, -> { order(id: :desc) }
  scope :without_user, ->(user) { where('repos.id NOT IN (:ids)', ids: user.authorized_repos.map(&:id)) }
  scope :in_team, ->(team) { where('repos.id IN (:ids)', ids: team.repos.map(&:id)) }
  scope :in_namespace, ->(namespace) { where(namespace_id: namespace) }
  scope :last_push_at_from, ->(time) { where('repos.last_push_at > ?', time) }
  scope :sorted_by_activity, -> { order('repos.last_activity_at DESC') }
  scope :sorted_by_push, -> { order('repos.last_push_at DESC') }
  scope :sorted_by_stars_count, -> { order(stars_count: :desc) }
  scope :sorted_by_watch_star_fork, -> { order('repos.forks_count + repos.stars_count + repos.watches_count desc') }
  scope :personal, ->(user) { where(namespace_id: user.namespace_id) }
  scope :joined, ->(user) { where('repos.namespace_id != ?', user.namespace_id) }
  scope :created_by, ->(user) { where(creator_id: user.id) }
  scope :joined_by, ->(user) { joins(:users_repos).where('"users_repos".user_id = ?', user) }
  scope :public_only, -> { where(visibility: PUBLIC) }
  scope :unblock, -> { where(block: 'unblock') }
  scope :template_enabled, -> { where(template_enabled: true) }
  scope :internal_only, -> { where(visibility: INTERNAL).where('repos.parent_id > -1') }
  scope :public_or_internal_only, -> { where(visibility: [ PUBLIC, INTERNAL ]).where('repos.parent_id > -1') }
  scope :not_fork, -> { where('repos.parent_id=0') }
  scope :forked_but_parent_not_in, ->(team) { where('"repos".parent_id > 0 AND "repos".team_id = ?', team.id).joins("INNER JOIN \"repos\" parent ON (repos.parent_id = parent.id AND parent.team_id != #{team.id})") }
  scope :forked, -> { where('repos.parent_id != 0') }
  scope :fork_from, ->(id) { where('parent_id > 0 AND parent_id = ?', id) }
  scope :not_fork_or_in, ->(team) { where('repos.parent_id=0 OR repos.namespace_id=?', team.id) }
  scope :forked_by, ->(user) { where('"repos".creator_id = ? AND "repos".parent_id != 0', user.id) }
  scope :had_forked_by, ->(repo_id, user_id) { where(parent_id: repo_id, creator_id: user_id) }
  scope :private_only, -> { where(visibility: PRIVATE).where('repos.parent_id > -1') }
  scope :with_target, ->(target_id) { joins(:repo_tag_refs).where(repo_tag_refs: { repo_tag_id: target_id }) }
  scope :with_category, ->(category_id) { joins(:repo_category_refs).where(repo_category_refs: { repo_tag_id: category_id }).uniq }
  scope :with_language, ->(lang_id) { where(lang_id:) }
  scope :explore, -> { public_only.not_fork.joins(:repo_category_refs).uniq }
  scope :public_in_team, ->(team_id) { where(team_id:, visibility: [ PUBLIC, INTERNAL ]) }
  scope :not_private_ent_repo, -> () { where('"repos".team_id = ? OR "repos".visibility = ?', 0, 'public') }
  scope :with_0_or_5_contributors, -> { joins(:repo_info).where('contributors_count = 0 or contributors_count >= 5') }
  scope :public_and_team_internal, ->(team_id) { where('team_id = ? and visibility = ? or visibility = ?', team_id, INTERNAL, PUBLIC) }
  scope :public_and_team_all, ->(team_id) { where('team_id = ? or visibility = ?', team_id, PUBLIC) }
  scope :block_repos, -> { where("block <> 'unblock'") }
  scope :belong_to_team, -> { where('team_id != 0') }
  scope :without_team, -> { where(team_id: 0) }
  scope :in_team, ->(team_id) { where(team_id:) }

  scope :started, -> { where(status: START) }
  scope :stopped_and_closed, -> { where(status: [ STOP, CLOSE ]) }
  scope :explore_topic_repo, ->(ident) { joins(:repo_labels).uniq.where(repo_labels: { block: 'unblock', ident: }) }
  scope :not_belong_any_project, -> do
    joins('LEFT JOIN "project_repo_refs" ON "project_repo_refs"."repo_id" = "repos"."id"')
      .where(project_repo_refs: { id: nil })
  end
  scope :belong_project, ->(project_id) do
    joins(:project_repo_refs).where(project_repo_refs: { project_id: })
  end
  scope :belong_milestone, ->(milestone_id) do
    joins(:repo_milestone_refs).where(repo_milestone_refs: { milestone_id: })
  end
  scope :import_urls, ->(import_urls) do
    urls = Array(import_urls).each_with_object([]) do |import_url, array|
      next if import_url.blank?
      without_git_url = import_url.sub(/\.git$/i, '')
      with_git_url = "#{without_git_url}.git"
      array << with_git_url << without_git_url
    end
    where(import_url: urls)
  end

  enumerize :tickets_tracker, in: (Gitskiff.config.gitskiff.tickets_tracker.keys).append(:gitskiff), default: :gitskiff

  enum :visibility, { private: 'private', public: 'public', internal: 'internal' }, prefix: :visibility

  PRIVATE = 'private'
  PUBLIC = 'public'
  INTERNAL = 'internal'

  PUBLIC_ENUM = [ PRIVATE, PUBLIC, INTERNAL ]

  ROOT_TEMPLATE_FILE = %w[.gitskiff .gitignore readme.en.md readme.md]

  DENIED_PATHS = %w[admin dashboard groups help profile repos search codes fork_repo fork_code git-upload-pack git-receive-pack HEAD refs]
  DENIED_POSTFIX = %w[.git .wiki .code .team]

  REPO_DESCRIPTION_MIN_LEN = 10

  BLOCK_PUSH_LIMIT = 4
  BLOCK_PUSH_KEY = 'BLOCK_PUSH_KEY'.freeze

  REPO_TO = {
    'PERSON' => 'REPO_TO_PERSON',
    'MEMBER' => 'REPO_TO_MEMBER',
    'REPO_GROUP' => 'REPO_TO_REPO_GROUP',
    'GROUP' => 'REPO_TO_GROUP',
    'TEAM' => 'REPO_TO_TEAM'
  }.freeze

  REJEECT_REPO = 'REJEECT_REPO'.freeze
  SYNC_FORK = 'SYNC_FORK'.freeze

  MAX_SEARCH_RESULT = 10000.freeze
  LARGE_LIMIT = 1000.freeze

  GIT_INGORE_LANGUAGE_GLOBAL = Dir.entries("#{Gitskiff.config.gitskiff.gitignore_path}/Global").
    select { |file| file.end_with?('.gitignore') }.
    map { |file| File.basename(file, '.gitignore') }

  GIT_INGORE_LANGUAGE = (Dir.entries(Gitskiff.config.gitskiff.gitignore_path).
    select { |file| file.end_with?('.gitignore') }.
    map { |file| File.basename(file, '.gitignore') } +
    GIT_INGORE_LANGUAGE_GLOBAL).sort

  ONE_HOUR = 3600

  REFRESHING = 'refreshing'
  REFRESHED = 'refreshed'
  PENDING = 'pending'
  REPO_REFRESH_COOL_DOWN_TIME = 1.day
  REPO_REFRESH_COOL_DOWN_COUNT = 5

  TOKEN_SECRET = Settings.gitskiff['git_password']

  VISIBILITY_OPTIONS = [
    [ 'public',   PUBLIC   ],
    [ 'private',  PRIVATE ],
    [ 'internal', INTERNAL ]
  ].freeze

  require_dependency 'repo_tag'

  class << self
    def dropdown_filter(project_id = nil, milestone_id = nil)
      repos = self
      repos = repos.where(id: ProjectRepoRef.repo_ids(project_id)) if project_id.present? && project_id.to_i > 0

      if (priority_repo_ids = RepoMilestoneRef.where(milestone_id:).order('id desc').pluck(:repo_id)).present?
        repos = repos.order("CASE WHEN \"repos\".id in (#{priority_repo_ids.join(',')}) THEN 0 ELSE 1 END")
      end

      repos.order('CASE WHEN "repos".parent_id = 0 THEN 2 ELSE 3 END, "repos".name')
    end

    def abandoned
      where('repos.last_activity_at < ?', 6.months.ago)
    end

    def with_push
      where('repos.last_push_at IS NOT NULL')
    end

    def active
      joins(:tickets, :notes, :pull_requests).order('tickets.created_at, notes.created_at, pull_requests.created_at DESC')
    end

    def search(query)
      query = query.downcase.strip
      if query.include?('/')
        namespace_query, repo_query = query.split('/', 2)
        namespace = Namespace.where('path = :query', query: namespace_query).first

        if repo_query.present?
          search_repo_name(namespace, repo_query)
        else
          where(namespace_id: namespace.try(:id))
        end
      else
        search_repo_name(namespace, query)
      end
    end

    def search_repo_name(namespace, query)
      if namespace
        where("repos.namespace_id = :id AND (repos.id = :query_raw OR repos.\"name_new\" LIKE :query OR
          repos.\"path_new\" LIKE :query)", id: namespace.id, query_raw: query, query: "%#{query}%")
      else
        namespace = Namespace.where('path = :query', query:).first
        if namespace
          where("repos.namespace_id = :id OR (repos.id = :query_raw OR repos.\"name_new\" LIKE :query OR
            repos.\"path_new\" LIKE :query)", id: namespace.id, query_raw: query, query: "%#{query}%")
        else
          where("repos.id = :query_raw OR repos.\"name_new\" LIKE :query OR
            repos.\"path_new\" LIKE :query", query_raw: query, query: "%#{query}%")
        end
      end
    end

    def handle_http_response(result)
      status = result[:status] ? 'success' : 'error'
      request_args = result[:request_args]
      Gitskiff::AppLogger.info("baidu_search_request, status: #{status}, payload: #{request_args[:payload]}, params: #{request_args[:headers][:params]}, response_body: #{result[:response].body}")
      result[:response].body
    end

    def preload_data(repos, associations, options = {})
      ::ActiveRecord::Associations::Preloader.new.preload(repos, associations)
      repos
    end

    def get_total_count
      _total_count_ = Rails.cache.get('_repo_total_count_')
      if _total_count_.blank?
        _total_count_ = self.cache_total_count(self.count)
      end
      _total_count_.to_i
    end

    def cache_total_count(_total_count_)
      Rails.cache.write('_repo_total_count_', _total_count_, expires_in: 48.hours)
      _total_count_
    end

    def incr_total_count
      Rails.cache.increment('_repo_total_count_')
    end

    def select_language_cache
      return [] unless RepoTag.table_exists?

      Rails.cache.fetch('repo_languages', expires_in: 1.month) do
        RepoTag.unscoped.languages_without_cache.order('"order" ASC, repos_count DESC').to_a
      end
    end
  end

  alias_method :to_param, :path_with_namespace

  def saved?
    id && persisted?
  end

  def repo_id
    self.id
  end

  def rime_id
    "R#{id}"
  end

  def author
    creator
  end

  def code
    path
  end

  def less_desc?
    self.description&.size.to_i < REPO_DESCRIPTION_MIN_LEN
  end

  def sort_desc
    self.description.to_s.truncate(350)
  end

  def public_state_name
    visibility
  end

  def last_activity
    last_event
  end

  def last_activity_date
    last_activity_at || updated_at
  end

  def sync_name_new
    self.name_new = name
  end

  def sync_path_new
    self.path_new = path
  end

  def concurrence_quota
    5
  end

  def send_public_application(creator)
    @repo_public_application = RepoPublicApplication.find_by(repo_id: id)
    @repo_public_application.blank? ? RepoPublicApplication.create(repo_id: id, namespace_id:, creator_id: creator.id) : @repo_public_application
  end

  def public_audit_passed?
    self.visible?
  end

  def public_rejected?
    self.repo_public_application&.rejected?
  end

  def open_application?
    !!self.repo_info.try(:open_application)
  end

  def display_content(method)
    return self.send(method) if Gitskiff::SafeRequestStore.store[:current_user]&.is_admin?
    return self.send(method) unless self.visibility_public?

    self.send(method)
  rescue => e
    Gitskiff::AppLogger.error "repo display_#{method} has error: #{e.message}"
    self.send(method)
  end

  def pull_request_with_iid(iid)
    PullRequest.find_by_repo_iid(id, iid)
  end

  def pull_request_with_iid!(iid)
    PullRequest.find_by_repo_iid!(id, iid)
  end

  def pull_request_with_id(iid)
    PullRequest.find_by_repo_id(id, iid)
  end

  def pull_request_with_id!(iid)
    PullRequest.find_by_repo_id!(id, iid)
  end

  def ticket_with_ident_or_iid_or_id(identifier)
    Ticket.find_by_ident_or_iid_or_id(id, identifier)
  end

  def can_add_attach?
    in_team? || repo_category_tags.present?
  end

  def special?
    repo_category_tags.present?
  end

  def ticket_authors(result_type = nil, state = nil)
    ticket_authors = User.joins(:tickets).where(tickets: { repo_id: id })
    ticket_authors = ticket_authors.where(tickets: { state: }) if state.present?
    ticket_authors = ticket_authors.active.group('users.id')
    result_type == :count ? ticket_authors.size.size : ticket_authors
  end

  def ticket_assignees(result_type = nil, state = nil)
    ticket_assignees = User.joins(:assigned_tickets).where(tickets: { repo_id: id })
    ticket_assignees = ticket_assignees.where(tickets: { state: }) if state.present?
    ticket_assignees = ticket_assignees.active.group('users.id')
    result_type == :count ? ticket_assignees.size.size : ticket_assignees
  end

  def blockable_pulls(current_pull_request, search = nil)
    params = {}
    params[:search] = search if search.present?
    exclude_pull_request_ids = self.pull_requests.joins(:pull_request_blocks).ids.uniq
    if current_pull_request.present?
      exclude_pull_request_ids = exclude_pull_request_ids + current_pull_request.ref_pull_requests.ids
      exclude_pull_request_ids = exclude_pull_request_ids.push(current_pull_request.id)
    end
    pull_requests = self.pull_requests.where.not(id: exclude_pull_request_ids)
    params[:status] = 'opened'
    service = FilterContext.new(pull_requests, params, 'pull_request')
    service.execute
  end

  def build_commit_note(commit)
    notes.new(commit_id: commit.id, noteable_type: 'Commit')
  end

  def releases_tag
    self.releases.map(&:tag_version)
  end

  def find_release(tag_version)
    self.releases.where(tag_version:)
  end

  def releases_count
    @releases_count ||= Rails.cache.fetch([ self.id, '@count@', :releases ].join(':')) do
      self.releases.count
    end
  end

  def latest_release_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.latest_release(id), Release, blank_data: nil) do
      releases.recent.first&.id
    end
  end

  def used_default_tickets_tracker?
    self.tickets_tracker == Repo.tickets_tracker.default_value
  end

  def can_have_tickets_tracker_id?
    self.tickets_enabled && !self.used_default_tickets_tracker?
  end

  def pr_visible_to_master?
    !repo_info.pr_master_only.zero?
  end

  def wiki_count
    return 0 unless wiki = wiki_info&.wiki
    return 0 unless wiki.exists?

    Rails.cache.fetch([ 'wiki_count', self.id, wiki.commit.short_id ].join(':'), expires_in: 1.week) do
      wiki.pages.select { |page| page.title != '.keep' }.count
    end
  rescue
    0
  end

  def items_for(entity)
    case entity
    when 'ticket' then
      tickets
    when 'pull_request' then
      pull_requests
    end
  end

  def send_move_instructions
    self.users_repos.each do |member|
      Notify.delay.repo_was_moved(member.id)
    end
  end

  def create_or_update_forced_synchronization(args)
    return unless args.present?
    if sync_pro = ForcedSynchronization.find_by_repo_id(id)
      sync_pro.update(args)
    else
      create_forced_synchronization(args)
    end
  end

  def team_public?
    visibility_public? || visibility_internal?
  end

  def team_internal?
    visibility_internal? || visibility_private?
  end

  def pro_contest?
    ![ 'gitosc', 'github', 'csdn' ].include?(come_from)
  end

  def from_github?
    self.come_from == 'github'
  end

  def from_sync_group?
    self.come_from == 'sync-org-repos'
  end

  def user_star(user)
    return nil if !user.is_a?(User)
    Star.find_by(creator_id: user.id, repo_id: self.id)
  end

  def user_watch(user)
    return nil if !user.is_a?(User)
    Watch.find_by(self_id: user.id, repo_id: self.id)
  end

  def watchers
    User.joins(:watches).where(watches: { repo_id: self.id })
  end

  def watchers_with_batches(watch_type = 0)
    users = []
    Watch.where(repo_id: self.id, watch_type:).includes(:self).find_each(batch_size: 100) do |watch|
      users << watch.self
    end
    users
  end

  def stargazers
    User.joins(:stars).where(stars: { repo_id: self.id })
  end

  def repo_labels_with_cache(unblock = false)
    labels = RepoLabelRef.labels_with_cache(self)

    if unblock
      labels.select! { |l| l.block == RepoLabel::UNBLOCK }
    end

    labels
  end

  def repo_category_tags
    begin
      retries ||= 0
      RepoTag.find(RepoCategoryRef.repo_category_ids(self))
    rescue ActiveRecord::RecordNotFound
      Rails.cache.delete_multi(Array(RepoCategoryRef.repo_category_key(id)))
      retry if (retries += 1) < 2
    end
  end

  def fetch_repo_category
    return @fetch_repo_category if defined?(@fetch_repo_category)
    categories = self.repo_category_tags
    has_first_category = false
    @fetch_repo_category ||= {}
    if categories.present?
      categories.each do |category|
        first_category = get_first_repo_category(category) unless has_first_category
        if first_category
          has_first_category = true
          @fetch_repo_category[first_category[:ident]] = first_category[:name]
        end
        if first_category.nil? || first_category.id != category.id
          @fetch_repo_category[category[:ident]] = category[:name]
        end
      end
    end
    @fetch_repo_category
  rescue
    {}
  end

  def get_first_repo_category(category)
    if category.parent_id == RepoTag.repo_category_id
      category
    elsif category.parent.try(:parent_id) == RepoTag.repo_category_id
      category.parent
    end
  end

  def update_tags(tag_ids)
    current_tags = repo_tags.map(&:id)
    tags_to_remove = current_tags.select { |tag_id| !tag_ids.include?(tag_id) }
    tags_to_add = tag_ids.select { |tag_id| !current_tags.include?(tag_id) }

    RepoTagRef.transaction do
      RepoTagRef.destroy_all(repo_id: id, repo_tag_id: tags_to_remove)
      tags_to_add.each { |tag_id| RepoTagRef.create(repo_id: id, repo_tag_id: tag_id) }
    end

    true
  rescue
    false
  end

  def language
    RepoTag.find_by(id: lang_id)
  end

  def android_repo?
    language.try(:name) == 'Android'
  end

  def keywords
    if self.language
      [ self.name, self.language.name ].join(',')
    else
      self.name
    end
  end

  def can_send_email?
    can_send_email
  end

  def search_code_commits_record(commits)
    return if !self.visibility_public? || self.fork? || self.block?
    commits.reverse().each do |commit|
      RepoChangeRecord.create(
        action: RepoChangeRecord::UNDEIFIN_RECORD, repo_id: self.id,
        fields: ({ "commit": { "old": commit&.parent_id.to_s, "new": commit&.id.to_s },
                   "event_time": commit&.committed_date }).to_json,
        baidu_opt: RepoChangeRecord::CHECKIN_OPT)
    end
  end

  def find_service(list, name)
    list.find { |service| service.to_param == name }
  end

  def filter_repo_path
    errors.add(:path, :exclusion) if Gitskiff::Validate.filter_repo_path.include?(path)
  end

  def public_validate
    return unless visibility_changed?
    valid_values = in_team? ? [ 'private', 'public', 'internal' ] : [ 'private', 'public' ]
    self.visibility = :private unless valid_values.include?(visibility)
  end

  def check_empty_repo
    self.errors.add(:base, 'Empty repository cannot be set as public repository') if repository.empty?
  end

  def check_limit
    unless namespace.can_create_repo?
      i18n_text = if namespace.type == 'Team' || namespace.in_team?
                    'team'
                  else
                    'personal'
                  end
      errors[:count_limit] << "You have reached the #{i18n_text} repository limit of #{namespace.repo_count_quota}"
    end
  rescue
    errors[:base] << 'Unable to check if you can create a repository, please contact the administrator!'
  end

  def repo_path_validate
    unless skip_path_format || Gitskiff::Regex.repo_path_regex =~ path
      errors.add(:path, :path_format_error)
    end

    if DENIED_PATHS.include?(path)
      errors.add(:path, ('Repository names that are not allowed: %{path}' % { path: }))
    end

    DENIED_POSTFIX.each do |postfix|
      errors.add(:path, ('Repository path cannot end with %{postfix}' % { postfix: })) if path.end_with?(postfix)
    end
  end

  def repo_path_new_validate
    unless skip_path_format || Gitskiff::Regex.repo_path_regex =~ path_new
      errors.add(:path_new, :path_format_error)
    end

    if DENIED_PATHS.include?(path_new)
      errors.add(:path, ('Repository names that are not allowed: %{path}' % { path: path_new }))
    end

    DENIED_POSTFIX.each do |postfix|
      errors.add(:path_new, ('Repository path cannot end with %{postfix}' % { postfix: })) if path_new.end_with?(postfix)
    end
  end

  def update_wiki_sorts
    return if wiki_info.blank?
    list_service = Wikis::ListService.new(nil, self.creator, wiki_info)
    Rails.cache.delete(list_service.redis_key)
    wikis = list_service.wikis
    if wikis[:code] == 200 && wikis[:msg].present?
      sort_ids = wikis[:msg].collect { |wiki| wiki[:sort_id] }
      wiki_sorts = wiki_info.wiki_sorts
      wiki_sort_ids = wiki_sorts.pluck(:id)
      delete_ids = wiki_sort_ids - sort_ids
      wiki_sorts.where(id: delete_ids).destroy_all if delete_ids.present?
      wiki_sorts.where(id: sort_ids).update_all(team_id: self.team_id, editing_user_id: nil, version: nil) if sort_ids.present?
    end
    wiki_info.update(last_updated_at: Time.now)
  end

  def repository_merge_way(params)
    merge_disabled_params = params.has_key?(:merge_enabled) && !params[:merge_enabled] != self.merge_disabled ? !params[:merge_enabled] : self.merge_disabled

    squash_disabled_params = params.has_key?(:squash_enabled) && !params[:squash_enabled] != self.squash_disabled ? !params[:squash_enabled] : self.squash_disabled

    rebase_disabled_params = params.has_key?(:rebase_enabled) && !params[:rebase_enabled] != self.rebase_disabled ? !params[:rebase_enabled] : self.rebase_disabled

    if params.has_key?(:merge_enabled)
      self.merge_disabled = merge_disabled_params
    end

    if params.has_key?(:squash_enabled)
      self.squash_disabled = squash_disabled_params
    end

    if params.has_key?(:rebase_enabled)
      self.rebase_disabled = rebase_disabled_params
    end

    if params[:default_merge_method].present?
      repo_info.pr_merge_default_option = params[:default_merge_method]
    end

    repo_bits = {
      'merge': merge_disabled,
      'squash': squash_disabled,
      'rebase': rebase_disabled
    }
    res_true = []
    res_false = []
    repo_bits.each do |key, value|
      if value
        res_true.push(key)
      else
        res_false.push(key)
      end
    end

    if self.merge_disabled && repo_info.pr_merge_default_option == 'merge' ||
       self.squash_disabled && repo_info.pr_merge_default_option == 'squash' ||
       self.rebase_disabled && repo_info.pr_merge_default_option == 'rebase'
      errors.add(:base, ('>- The current repository Pull Request has been closed %{close_pr} merge and does not support setting it as the default merge method. The' % { close_pr: res_true.join('/'), open_pr: res_false.join('/') }))
    end

    errors.add(:base, 'Please select at least one merge method') if repo_bits.values.all?(true)
  end

  def ban_change_private?
    current_user = Gitskiff::SafeRequestStore.store[:current_user]
    return false if current_user&.is_admin?

    page.present? && page.status.present?
  end

  def check_ban_change_private
    if ban_change_private? && !visibility_public?
      errors.add(:base, 'This repository has enabled Gitskiff Pages service and cannot be converted to a private repository')
      false
    end
  end

  def modify_repo_category_tag_by_ids(repo_tag_ids)
    self.repo_category_tags_without_cache_ids = repo_tag_ids
    Rails.cache.delete_multi(Array('explore_repos_count'))
    self.reload.update_repo_radar
  end

  def modify_repo_category_tag_by_idents(repo_tag_idents)
    return if repo_tag_idents.blank?
    repo_tag_ids = RepoTag.joins(:parent).where("parents_repo_tags.parent_id = #{RepoTag.repo_category_id} or repo_tags.parent_id = #{RepoTag.repo_category_id}").where(ident: repo_tag_idents).pluck('repo_tags.id')
    if repo_tag_ids.length < repo_tag_idents.to_a.length && default_repo_tag
      repo_tag_ids << default_repo_tag.id
    end
    modify_repo_category_tag_by_ids(repo_tag_ids)
  end

  def update_repo_radar
    begin
      now_version = RepoRadar.maximum(:version).to_i
      return if RepoRadar.find_by(repo_id: self.id, version: now_version)
      if self.category_id != 0 && self.root_id.blank? && self.visibility_public?
        url = "#{Settings.repo_exponent.updated_host}/caculate?token=#{Settings.repo_exponent.token}&repo_id=#{self.id}"
        res = RestClient::Request.execute(method: :get, url:, timeout: 5.seconds)
        AddRepoRadarWorker.perform_in(1800.second, self.id)
      end
    rescue => exception
      Gitskiff::AppLogger.error "#{self.class.name}##{__method__} raise #{exception}"
    end
  end

  def default_repo_tag
    @default_repo_tag ||= RepoTag.find_by(ident: 'other-open-source')
  end

  def verified_ip?
    true
  end

  def legal_ip?(login_ip_first)
    true
  end
end
