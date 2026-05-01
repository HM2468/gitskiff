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
#  ticket_comment         :boolean          default(FALSE)
#  tickets_enabled        :boolean          default(TRUE), not null
#  tickets_tracker        :string(191)      default("gitskiff"), not null
#  lang_stats            :text
#  last_activity_at      :datetime
#  last_push_at          :datetime
#  level                 :integer          default(0)
#  name                  :string(191)
#  name_new              :string(191)
#  origin_url            :string(255)
#  path                  :string(191)
#  path_new              :string(191)
#  public                :integer          default(1), not null
#  pull_requests_enabled :boolean          default(TRUE), not null
#  stars_count           :integer          default(0)
#  status                :integer          default(0)
#  storages              :string(255)
#  template_enabled      :boolean          default(FALSE), not null
#  watches_count         :integer          default(0)
#  wiki_enabled          :boolean          default(TRUE), not null
#  created_at            :datetime
#  updated_at            :datetime
#  category_id           :integer          default(0)
#  creator_id            :integer
#  domain_id             :integer          default(1)
#  tickets_tracker_id     :string(191)
#  lang_id               :integer          default(0)
#  namespace_id          :integer
#  parent_id             :integer          default(0), not null
#  pool_repository_id    :bigint(8)
#  root_id               :integer
#  setting_template_id   :integer
#  team_id               :integer          default(0), not null
#  template_id           :integer
#
# Indexes
#
#  index_repos_on_bits                                           (bits)
#  index_repos_on_created_at_and_parent_id                       (created_at,parent_id)
#  index_repos_on_creator_id                                     (creator_id)
#  index_repos_on_disk_path                                      (disk_path)
#  index_repos_on_import_url                                     (import_url)
#  index_repos_on_license_last_push_at                           (parent_id,public,license,last_push_at)
#  index_repos_on_license_stars_count                            (parent_id,public,license,stars_count)
#  index_repos_on_namespace_id                                   (namespace_id)
#  index_repos_on_namespace_id_and_created_at                    (namespace_id,created_at)
#  index_repos_on_namespace_id_and_name_new                      (namespace_id,name_new) UNIQUE
#  index_repos_on_namespace_id_and_path_new                      (namespace_id,path_new) UNIQUE
#  index_repos_on_parent_id_and_created_at                       (parent_id,created_at)
#  index_repos_on_parent_id_and_public_and_last_push_at          (parent_id,public,last_push_at)
#  index_repos_on_parent_id_and_public_and_recomm_and_recomm_at  (parent_id,public,recomm,recomm_at)
#  index_repos_on_parent_id_and_public_and_stars_count           (parent_id,public,stars_count)
#  index_repos_on_parent_public_lang_license_push                (parent_id,public,lang_id,license,last_push_at)
#  index_repos_on_parent_public_lang_license_stars               (parent_id,public,lang_id,license,stars_count)
#  index_repos_on_parent_public_lang_push                        (parent_id,public,lang_id,last_push_at)
#  index_repos_on_parent_public_lang_stars                       (parent_id,public,lang_id,stars_count)
#  index_repos_on_path_and_namespace_id                          (path,namespace_id) UNIQUE
#  index_repos_on_pool_repository_id                             (pool_repository_id)
#  index_repos_on_public_and_status                              (public,status)
#  index_repos_on_recomm_self_and_updated_at                     (recomm_self,updated_at)
#  index_repos_on_root_id_and_created_at                         (root_id,created_at)
#  index_repos_on_team_id                                        (team_id)
#  index_repos_on_team_id_and_status                             (team_id,status)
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

  USE_TEAM_TEMPLATE = '1'
  USE_REPO_TEMPLATE = '2'

  bitfield :bits, 2 ** 0 => :visible, 2 ** 1 => :reviewing, 2 ** 2 => :cla_enabled,
                  2 ** 3 => :cla_must_sign, 2 ** 4 => :merge_disabled, 2 ** 5 => :squash_disabled, 2 ** 6 => :rebase_disabled,
                  2 ** 7 => :readonly_ticket, 2 ** 8 => :readonly_pull_request, 2 ** 9 => :use_team_template, 2 ** 10 => :use_repo_template

  # acts_as_taggable_on :tickets_default_labels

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
  has_many :events # , dependent: :delete_all
  has_many :repo_statistics, dependent: :destroy
  has_many :user_statistics, dependent: :destroy
  has_many :pull_requests, dependent: :destroy
  has_many :pulled_requests, foreign_key: 'source_repo', class_name: 'PullRequest'
  has_many :tickets # dependent: :destroy is processed at after_destroy
  has_many :repo_milestone_refs # dependent: :destroy is processed at after_destroy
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
  delegate :lightweight_pr_enabled, :lightweight_pr_enabled?, :online_edit_enabled, :online_edit_enabled?,
           to: :repo_info, allow_nil: true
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
  team = 0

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

  def reset_review_rules
    self.pr_review_rules.destroy_all
    init_default_review_rule
  end

  def init_default_review_rule(sync_assigns = false)
    default_rule = pr_review_rules.find_by(default: true)
    return default_rule if default_rule

    review_condition = 1
    test_condition = 1
    api_review_condition = 0

    if sync_assigns
      _repo_info = self.repo_info.reload
      review_condition = _repo_info.pr_assign_num
      test_condition = _repo_info.pr_test_num
      api_review_condition = _repo_info.pr_api_review_num
    end
    rule_payload = {
      wildcard: '*',
      strategy: ::PrReviewRule::NUM,
      review_condition:,
      test_condition:,
      api_review_condition:,
      default: true,
      weight: 1,
      operator_id: self.creator_id,
      created_at: self.created_at,
      updated_at: self.created_at
    }

    rule = begin
      self.pr_review_rules.create(rule_payload)
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    if rule
      if sync_assigns
        RepoPrAssign.where(repo_id: self.id, pr_review_rule_id: 0).update_all(pr_review_rule_id: rule.id)
      else
        assigns = [
          { user_id: self.creator_id, assign_type: :assign, pr_review_rule_id: rule.id },
          { user_id: self.creator_id, assign_type: :test, pr_review_rule_id: rule.id }
        ]

        self.repo_pr_assigns.create(assigns)
      end
    end
    rule
  end

  def default_assigns(branch_name = nil)
    match_review_rule(branch_name).repo_pr_assigns
  end

  def default_review_refs(branch_name = nil)
    match_review_rule(branch_name).assigners
  end

  def default_test_refs(branch_name = nil)
    match_review_rule(branch_name).testers
  end

  def match_review_rule(branch_name = nil)
    branch_name.present? ? PrReviewRule.match(pr_review_rules.match_order, branch_name, self) : default_review_rule
  end

  def default_reviewers(branch_name = nil)
    User.where(id: default_review_refs(branch_name).pluck(:user_id))
  end

  def default_testers(branch_name = nil)
    User.where(id: default_test_refs(branch_name).pluck(:user_id))
  end

  # :pr_assign_num, :pr_test_num, :pr_api_review_num
  %i[pr_assign_num pr_test_num pr_api_review_num].each do |method_name|
    method_map = { pr_assign_num: :review, pr_test_num: :test, pr_api_review_num: :api_review }

    define_method(method_name) do
      self.default_review_rule.send("#{method_map[method_name]}_condition")
    end
  end

  def match_branch_rule?(current_user, branch_name)
    push_config = self.fetch_push_config
    restrict_branch_enabled = push_config&.restrict_branch
    except_manager = push_config&.except_manager

    return true unless restrict_branch_enabled
    return true if except_manager && can?(current_user, :setting, self)

    branch_rules = self.fetch_branch_rules
    return true unless branch_rules.size > 0

    can_push = false
    branch_rules.each do |rule|
      if rule =~ branch_name
        can_push = true
        break
      end
    end

    can_push
  end

  def less_desc?
    self.description&.size.to_i < REPO_DESCRIPTION_MIN_LEN
  end

  def all_user_ids
    user_ids = users_with_cache.map(&:id)
    return user_ids if team_id == 0
    user_ids.uniq
  end

  def all_users
    User.where(id: all_user_ids)
  end

  def only_has_gitskiff_template?
    files = repository.tree.entries.map { |file| file.name.downcase } rescue []
    (files - ROOT_TEMPLATE_FILE).size == 0
  end

  def readme_not_allow?
    return true if empty_repo?
    return true unless readme.present?
    readme_data = self.readme.data

    [ 'zh-CN', 'en' ].each do |lang|
      return true if readme_data == self.init_readme_content(lang, false)
    end

    false
  end

  def started?
    self.status == START
  end

  def stopped?
    self.status == STOP
  end

  def ha_enabled?
    storages.end_with?('praefect-pub-gitskiff')
  end

  def closed?
    self.status == CLOSE
  end

  def status_name
    STATUS_NAMES[self.status]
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

  # @param user [User]
  # @return String
  def human_brief_role(user)
    if creator_id == user.id
      'Owner'
    elsif can?(user, :is_team_member, self)
      'Member'
    else
      'Visitor'
    end
  end

  def send_public_application(creator)
    @repo_public_application = RepoPublicApplication.find_by(repo_id: id)
    @repo_public_application.blank? ? RepoPublicApplication.create(repo_id: id, namespace_id:, creator_id: creator.id) : @repo_public_application
  end

  def public_audit_passed?
    self.visible?
  end

  def storage_name_primary?(storage_name: nil)
    return false if storage_name.blank?
    return true if storage_name == storages

    metadata = repository.metadata rescue nil
    return false if metadata.blank?
    return false if metadata.primary.blank?

    metadata.primary == storage_name
  end

  # @param [String] name
  def fetch_protected_branch_by_name(name)
    ProtectedBranch.find_by(name:, repo_id: id)
  end

  def display_content(method)
    return self.send(method) if Gitskiff::SafeRequestStore.store[:current_user]&.is_admin?
    return self.send(method) unless self.visibility_public?

    self.send(method)
  rescue => e
    Gitskiff::AppLogger.error "repo display_#{method} has error: #{e.message}"
    self.send(method)
  end

  def name_namespace_desc
    "#{self.name_with_namespace}: #{self.description}"
  end

  def name_with_desc
    "#{self.name}: #{self.description}"
  end

  def sort_desc
    self.description.to_s.truncate(350)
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
    recomm? || in_team? || (repo_category_tags.present?)
  end

  def special?
    recomm? || repo_category_tags.present?
  end

  def too_big?
    is_block?('too_big')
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

    def access_options
      UsersRepo.access_roles
    end

    def find_by_id(id)
      find_by(id: id.to_i)
    end

    def find_with_namespace(repo_full_path)
      return nil if repo_full_path.blank?
      if repo_full_path.include?('/')
        repo_full_path = repo_full_path.tr('+', '.')
        repo_full_path = repo_full_path.split('/')

        repo_path = repo_full_path.pop
        namespace_full_path = repo_full_path.join('/')
        find_repo_with_history(namespace_full_path, repo_path, 0)
      else
        where(path: repo_full_path, namespace_id: nil).last
      end
    end

    def has_repo_namespace?(space_path, repo_path, namespace)
      return true if space_path.present? && namespace&.complete_path&.downcase == space_path&.downcase

      ResourcePathHistories::RepoPathHistory.valid_history_repo_path?(space_path, repo_path)
    end

    def find_repo_with_history(namespace_path, repo_path, invoke_count)
      return nil if invoke_count > 1
      invoke_count = invoke_count + 1

      namespace = Namespace.find_by_path(namespace_path)
      return nil unless namespace

      return nil unless has_repo_namespace?(namespace_path, repo_path, namespace)

      repo = find_by(namespace_id: namespace.id, path: repo_path)
      return repo unless repo.nil?

      repo_history_path = ResourcePathHistories::RepoPathHistory.get_real_path_by_history(namespace_path, repo_path)
      return nil unless ResourcePathHistories::RepoPathHistory.valid_repo_history?(repo_history_path)

      reloaded_repo_path = repo_history_path[:used_path]
      repo = find_by(namespace_id: namespace.id, path: reloaded_repo_path)
      return repo if repo.present?

      reloaded_space_path = repo_history_path[:belongs_namespace_path]
      find_repo_with_history(reloaded_space_path, reloaded_repo_path, invoke_count)
    end

    def handle_http_response(result)
      status = result[:status] ? 'success' : 'error'
      request_args = result[:request_args]
      Gitskiff::AppLogger.info("baidu_search_request, status: #{status}, payload: #{request_args[:payload]}, params: #{request_args[:headers][:params]}, response_body: #{result[:response].body}")
      result[:response].body
    end

    def ticket_authors_by_repos(repo_ids)
      User.joins(:tickets)
          .where(tickets: { repo_id: repo_ids })
          .group('users.id')
    end

    def ticket_assignees_by_repos(repo_ids)
      User.joins(:assigned_tickets)
          .where(tickets: { repo_id: repo_ids })
          .group('users.id')
    end

    def find_forked_repo_from_namespace(repo, namespace_path)
      root_ids = [ repo.id ]

      root_ids << repo.root_id if repo.root_id.to_i.positive?

      joins(:namespace).where(namespaces: { path: namespace_path })
                       .where(root_id: root_ids)
                       .first
    end

    def find_forked_repos_from_namespace(root_id, namespace_paths)
      return none unless root_id.positive?

      joins(:namespace).where(namespaces: { path: namespace_paths }, repos: { root_id: })
    end

    def import_repo_limit
      3.gigabytes
    end

    def preload_data(repos, associations, options = {})
      ::ActiveRecord::Associations::Preloader.new.preload(repos, associations)
      repos
    end
  end

  def changed_owner(owner)
    self.update_attribute(:creator_id, owner.id)
    user_repo = self.users_repos.find_by_user_id(owner.id)
    if user_repo.present?
      user_repo.update_attribute(:repo_access, UsersRepo::MASTER)
    else
      self.team(true) << [ owner, UsersRepo::MASTER ]
    end
  end

  def team(skip_validate_overflow = false)
    @team ||= RepoTeam.new(self, skip_validate_overflow)
  end

  def legacy_storages
    if team_id == Team::OPENHARMONY_ID
      team&.address || namespace.address
    else
      namespace.address
    end
  end

  def repository_prefix
    StoragesAndDiskPath::REPOSITORY_PATH_PREFIX
  end

  def repository
    @repository ||= ::Repository.new(self)
  end

  def reload_repository
    @repository = nil
  end

  def git_objects_poolable?
    storages == '192.168.3.50' &&
      hashed_disk_path? && !fork? && visibility_public? && repository.exists?
  end

  def create_new_pool_repository
    return unless git_objects_poolable?
    return pool_repository if pool_repository

    pool = PoolRepository.find_or_create_by!(storages:, source_repo: self)
    update_column(:pool_repository_id, pool.id)

    pool.schedule unless pool.scheduled?
    pool
  end

  def join_pool_repository
    return unless pool_repository

    ObjectPool::JoinWorker.perform_async(pool_repository.id, self.id)
  end

  def link_pool_repository
    pool_repository&.link_repository(repository)
  end

  def leave_pool_repository
    pool_repository&.mark_obsolete_if_last(repository)
  end

  def parent_path_with_namespace
    parent.try(:path_with_namespace) || root.try(:path_with_namespace)
  end

  def close_repo
    @repository && @repository.close
  end

  def saved?
    id && persisted?
  end

  def import?
    import_url.present?
  end

  def forks
    @forks ||= Repo.where(parent_id: id)
  end

  def fork?
    self.parent_id >= 1
  end

  def root_repo
    self.root.present? ? self.root : self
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

  def web_url
    [ Gitskiff.config.gitskiff.url, path_with_namespace ].join('/')
  end

  def build_commit_note(commit)
    notes.new(commit_id: commit.id, noteable_type: 'Commit')
  end

  def last_activity
    last_event
  end

  def last_activity_date
    last_activity_at || updated_at
  end

  def repo_id
    self.id
  end

  # return ["v1.0", "v1.3"]
  def releases_tag
    self.releases.map(&:tag_version)
  end

  def find_release(tag_version)
    self.releases.where(tag_version:)
  end

  def used_default_tickets_tracker?
    self.tickets_tracker == Repo.tickets_tracker.default_value
  end

  def can_have_tickets_tracker_id?
    self.tickets_enabled && !self.used_default_tickets_tracker?
  end

  def can_sync_default_branch?
    github_or_gitskiff = import_url.present? ? %w[github.com gitskiff.com].include?(URI(import_url).host) : false
    github_or_gitskiff || parent.present?
  end

  def pr_visible_to_master?
    !repo_info.pr_master_only.zero?
  end

  def can_readonly?
    repo_info&.can_readonly
  end

  def paid_team_and_can_readonly?
    is_paid_team_repo? && can_readonly?
  end

  # For compatibility with old code
  def code
    path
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

  def old_path_with_namespace
    "#{namespace.path.downcase}/#{path_was}"
  end

  def path_with_old_namespace
    old_namespace = Namespace.find_by(id: namespace_id_was)
    old_namespace ? "#{old_namespace.path.downcase}/#{path}" : nil
  end

  def path_with_namespace_changed?
    self.path_changed? ||
      self.namespace_id_changed? ||
      self.team_id_changed?
  end

  def owner
    if namespace
      namespace_owner
    else
      creator
    end
  end

  def team_member_by_name_or_email(name = nil, email = nil)
    user = users.where('name like ? or email like ?', name, email).first
    users_repos.where(user:) if user
  end

  # Get Team Member record by user id
  def team_member_by_id(user_id)
    users_repos.find_by_user_id(user_id)
  end

  def group_name_with_namespace
    @group_name_with_namespace ||= begin
                                     "#{namespace.display_complete_name rescue ' '}/#{name}"
                                   end.html_safe
  end

  def name_with_namespace
    @name_with_namespace ||= begin
                               "#{namespace.human_name rescue ' '}/#{name}"
                             end.html_safe
  end

  def name_without_top_namespace
    name_with_namespace.split('/')[1..-1].join('/')
  end

  def namespace_owner
    namespace.try(:owner)
  end

  def path_with_namespace
    namespace ? "#{namespace.complete_path}/#{path}" : path
  end

  def path_with_namespace_uri_encode
    return path_with_namespace unless path_with_namespace.include?('/')
    URI::DEFAULT_PARSER.escape(path_with_namespace, Regexp.new("[^#{URI::PATTERN::UNRESERVED}]"))
  end

  alias_method :to_param, :path_with_namespace

  def path_with_downcase_namespace
    namespace ? "#{namespace.complete_path.downcase}/#{path}" : path
  end

  def path_with_name
    namespace ? "#{namespace.complete_path}/#{name}" : name
  end

  def metrics_score
    radar = last_radar
    return 0 unless radar.present?
    radar.total_score
  end

  def can_access?
    return false if block? || creator.try(:blocked?)
    true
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

  def create_or_update_gitskiff_flow_branch(branch, type = 0, ref = 'master')
    return unless branch
    begin
      if repository.branch_names.exclude?(branch)
        repository.add_branch(branch, creator, ref)
        commit = repository.commit(ref)
        Branch.add!(self, creator.id, branch, commit)
      end
      branch = fetch_protected_branch_by_name(branch) || protected_branches.create(name: branch)
      branch.save
      branch.update_attribute(:branch_type, type.to_i)
    rescue => ex
      Gitskiff::AppLogger.error("add branch: #{branch}, error: #{ex.message}")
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

  def get_default_branch
    read_attribute(:default_branch)
  end

  def default_branch
    get_default_branch || discover_default_branch
  end

  def discover_default_branch
    return unless repository.exists?

    branch_name = repository.default_branch
    return branch_name if get_default_branch == branch_name

    update_column(:default_branch, branch_name)
    branch_name
  end

  def get_initial_branch
    @initial_branch ||= namespace.initial_branch
    @initial_branch ||= Gitskiff::Git::DEFAULT_REF_NAME
  end

  def update_default_branch(branch_name = nil)
    branch_name ||= repository.default_branch

    return branch_name if get_default_branch == branch_name

    raise ArgumentError, 'Branch name too long' if branch_name.length > 191

    update_column(:default_branch, branch_name)
    repository.set_default_branch(branch_name)

    after_update_default_branch

    branch_name
  rescue ArgumentError, Gitskiff::Git::Repository::GitError, Gitskiff::Git::Repository::NoRepository => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}, #{path_with_namespace}"
    nil
  end

  def sync_branch_to_db(current_user, branch_name = nil)
    branch_name ||= repository.default_branch
    raw_branch = repository.find_branch(branch_name)
    return if raw_branch.blank?

    begin
      Branch.add_or_recovery_by!(self, current_user.id, raw_branch.name, raw_branch.commit)
    rescue => ex
      # use sentry here
      nil
    end
  end

  def after_update_default_branch
    repo_info.update_code_of_conduct_path

    update_contributors_count
    update_lang_stats
    repository.copy_gitattributes(get_default_branch)
    repository.expire_branches_cache
    save_readme
    update_files_count
    update_commits_count
  end

  def default_protection_rule
    fetch_protected_branch_by_name(default_branch).try(:current_protection_rule).try(:wildcard)
  end

  def related_pull_request(branch)
    PullRequest.where(
      '(source_repo=:repo_id AND source_branch=:branch) OR (repo_id=:repo_id AND target_branch=:branch)',
      repo_id: self.id,
      branch:
    )
  end

  def clear_repo
    repository.remove
    repository.create_repository

    clean_readonly_items

    self.block = 'unblock'
    self.save

    releases.destroy_all
    pull_requests.destroy_all
    protected_branches.delete_all
    branches.destroy_all
    # update repo size after clear
    async_update_size

    on_repo_after_clear

    true
  end

  def valid_repo?
    repository.has_visible_content?
  rescue
    errors.add(:path, 'Invalid git repository path!')
    false
  end

  def empty_repo?
    repository.empty?
  end

  def has_push?
    events.code_push.exists?
  end

  def namespace_dir
    namespace.try(:path) || ''
  end

  def repo_exist?
    repository.exists?
  end

  def team_public?
    visibility_public? || visibility_internal?
  end

  def team_internal?
    visibility_internal? || visibility_private?
  end

  def public_state_name
    visibility
  end

  VISIBILITY_OPTIONS = [
    [ 'public',   PUBLIC   ],
    [ 'private',  PRIVATE ],
    [ 'internal', INTERNAL ]
  ].freeze

  def pro_contest?
    ![ 'gitosc', 'github', 'csdn' ].include?(come_from)
  end

  def forked_count
    if root
      root.forks_count
    else
      forks_count
    end
  end

  def upstream_repo_ids(this_repo = self, ids = [], index = 20)
    ids << this_repo.id
    this_parent = this_repo.parent_id.to_i.positive? ? (self.class.find(this_repo.parent_id) rescue nil) : nil
    if this_parent.blank? || index <= 0
      ids
    else
      upstream_repo_ids(this_parent, ids, index -= 1)
    end
  end

  # bug e.g:
  #   1. Create A
  #   2. Fork A to B
  #   3. Fork B to C
  #   4. Destroy A
  #   5. Fork C to D
  #   6. D do not can pull to B
  def can_pull
    ids = if self.root
            [ id, root_id ] + self.root.descendants.pluck(:id)
          elsif self.parent
            [ id, parent_id ] + self.parent.descendants.pluck(:id)
          else
            [ id ]
          end

    ids = ids.uniq - [ 0 ]
    self.class.find(ids) rescue []
  end

  def can_pull?(target)
    id == target.id ||
      (root_id.to_i > 0 && root_id.to_i == target.root_id.to_i) ||
      (root_id.to_i > 0 && root_id.to_i == target.id) ||
      (parent_id.to_i > 0 && parent_id.to_i == target.id) ||
      (root_id.to_i > 0 && root_id.to_i == target.parent_id.to_i) ||
      (parent_id.to_i > 0 && parent_id.to_i == target.parent_id.to_i)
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

  def user_fork(namespace_path)
    Repo.joins('inner join namespaces on repos.namespace_id = namespaces.id').where(
      'namespaces.complete_path=:path and (repos.parent_id=:repo_id OR repos.root_id=:repo_id OR repos.id=:repo_id OR repos.id=:parent_id OR repos.id=:root_id OR repos.root_id = :root_id)',
      repo_id: self.id,
      parent_id: self.parent_id,
      root_id: self.root_id,
      path: namespace_path
    ).order("case
              when repos.parent_id=#{self.id || -1} then 2
              when repos.id=#{self.parent_id || -1} then 2
              when repos.root_id=#{self.id || -1} then 1
              when repos.id=#{self.root_id || -1} then 1
              when repos.root_id=#{self.root_id || -1} then 3
              else 0
              end"
    ).first
  end

  def protected_branch_names
    @protected_branch_names ||= protected_branches.map(&:name)
  end

  def self.get_total_count
    _total_count_ = Rails.cache.get('_repo_total_count_')
    if _total_count_.blank?
      _total_count_ = self.cache_total_count(self.count)
    end
    _total_count_.to_i
  end

  def self.cache_total_count(_total_count_)
    Rails.cache.write('_repo_total_count_', _total_count_, expires_in: 48.hours)
    _total_count_
  end

  def self.incr_total_count
    Rails.cache.increment('_repo_total_count_')
  end

  def self.url_to_repo(path_with_namespace)
    "#{Gitskiff.config.gitskiff.ssh_path_prefix}#{path_with_namespace}.git"
  end

  # @params url [String] start with `http(s)://`
  def self.find_by_url(url)
    return unless url =~ Gitskiff::Regex.hosts_regx
    path_with_namespace = url.gsub(Gitskiff::Regex.hosts_regx, '').gsub(/(\.git|\/)$/, '')
    Repo.find_with_namespace(path_with_namespace)
  end

  def repo_access_human(member)
    repo_user_relation = self.users_repos.find_by_user_id(member.id)
    self.class.access_options.key(repo_user_relation.repo_access) if repo_user_relation
  end

  # Check if current branch name is marked as protected in the system
  def protected_branch?(branch_name)
    protected_branches.exists?(name: branch_name, branch_type: ProtectedBranch::PB_TYPE_PROTECTED)
  end

  def protected_branch_isreadonly?(branch_name)
    protected_branches.exists?(name: branch_name, branch_type: ProtectedBranch::PB_TYPE_READONLY)
  end

  def get_branch_type(branch_name)
    fetch_protected_branch_by_name(branch_name).try(:branch_type)
  end

  def commit
    repository.head_commit
  end

  def releases_count
    @releases_count ||= Rails.cache.fetch([ self.id, '@count@', :releases ].join(':')) do
      self.releases.count
    end
  end

  def tree
    repository.head_tree
  end

  def template_tree
    repository.tree(commit.id, '.gitosc')
  end

  def gitskiff_template_tree
    repository.tree(commit.id, '.gitskiff')
  end

  def github_template_tree
    repository.tree(commit.id, '.github')
  end

  def wait_fork?
    empty_repo? && in_fetch.present?
  end

  def readme
    @readme ||= tree.readme
  end

  def has_readme?
    tree && tree.has_readme?
  end

  def user_repo_ids_set
    @user_repo_ids_set ||= UsersRepo.user_repo_ids_set_with_cache(id)
  end

  def has_member?(user)
    member(user).present?
  end

  def member(user)
    begin
      retries ||= 0
      u_id = user.is_a?(User) ? user.id : user.to_i
      ids_set = user_repo_ids_set.find { |id_set| id_set[1] == u_id }
      return unless ids_set
      UsersRepo.find(ids_set[0])
    rescue ActiveRecord::RecordNotFound
      UsersRepo.expire_user_repo_ids_set_cache(id)
      @user_repo_ids_set = nil
      retry if (retries += 1) < 2
    end
  end

  def group_auth_by_member(user)
    nil
  end

  def users_with_cache
    UsersRepo.users_with_cache(id)
  end

  def pr_users_with_cache(assign_type)
    PullRequest.users_with_cache(id, assign_type)
  end

  def projects_with_cache
    ProjectRepoRef.projects_with_cache(id)
  end

  def projects_ids_with_cache
    ProjectRepoRef.project_ids_set_with_cache(id)
  end

  # @return [Array]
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

  def save_readme
    return unless self.visibility_public?
    readme_path = 'README.md'
    readme_blob = repository.blob_at('HEAD', readme_path)
    if readme_blob.present?
      if readme_blob.oid != repo_info.readme_oid
        content = readme_blob.data
        content = content.truncate(65000, omission: '') if content.length > 65535
        repo_info.update(readme_oid: readme_blob.oid, readme_content: content)
      end
    elsif repo_info.readme_oid.present?
      repo_info.update(readme_oid: nil, readme_content: nil)
    end
  rescue => ex
    false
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

  PUSH = [ AccessLog::SSH_PUSH, AccessLog::HTTP_PUSH ]
  PULL = [ AccessLog::SSH_PULL, AccessLog::HTTP_PULL ]
  YESTERDAY = 0
  TODAY = 1
  WEEK = 2
  MONTH = 3
  YEAR = 4
  ALL = 5

  ACCESS_LOG_DAYS = [
    Repo::YESTERDAY,
    Repo::TODAY,
    Repo::WEEK,
    Repo::MONTH,
    Repo::YEAR,
    Repo::ALL
  ]

  ACCESS_LOG_DAYS_HASH = {
    yesterday: Repo::YESTERDAY,
    today:     Repo::TODAY,
    week:      Repo::WEEK,
    month:     Repo::MONTH,
    year:      Repo::YEAR,
    all:       Repo::ALL
  }

  def access_push
    access(TODAY, PUSH)
  end

  def access_pull
    access(TODAY, PULL)
  end

  def download_zip_count
    access(TODAY, AccessLog::DOWNLOAD_ZIP)
  end

  def access(type = TODAY, stat_type = AccessLog::HTTP_ACCESS)
    now = DateTime.now

    if stat_type == :pull
      stat_type = PULL
    elsif stat_type == :push
      stat_type = PUSH
    end

    options = {
      repo_ids: [ self.id ],
      earliest_created_at: self.created_at.to_i
    }

    case type
    when YESTERDAY
      now = now.prev_day
      options.merge!({ stat_types: stat_type, year: now.year, month: now.month, day: now.day })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(year: now.year, month: now.month, day: now.day, stat_type:).count
      end
    when TODAY
      options.merge!({ stat_types: stat_type, year: now.year, month: now.month, day: now.day })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(year: now.year, month: now.month, day: now.day, stat_type:).count
      end
    when WEEK
      monday_date = get_monday_date
      options.merge!({ stat_types: stat_type, start_created_at: monday_date.to_i })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(stat_type:).where("created_at >= '#{monday_date.to_s(:date)}'").count
      end
    when MONTH
      options.merge!({ stat_types: stat_type, year: now.year, month: now.month })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(year: now.year, month: now.month, stat_type:).count
      end
    when YEAR
      options.merge!({ stat_types: stat_type, year: now.year })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(year: now.year, stat_type:).count
      end
    when ALL
      options.merge!({ stat_types: stat_type })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(stat_type:).count
      end
    when Hash
      options.merge!({ stat_types: stat_type, start_created_at: type[:begin].to_i, end_created_at: type[:end].to_i })
      AccessLogAdaptService.repo_access_log_count(options) do
        self.access_logs.where(stat_type:).where('created_at > :begin and created_at <= :end', type).count
      end
    end
  end

  def get_monday_date
    now = DateTime.now
    if now.wday == 0
      now = now - 6.day
    else
      now = now - now.wday + 1
    end
    now
  end

  def access_list
    self.access_logs.includes(:user).where('user_id > 0 and stat_type > 0').order('id desc')
  end

  def from_github?
    self.come_from == 'github'
  end

  def from_sync_group?
    self.come_from == 'sync-org-repos'
  end

  def block?
    block_status = block.present? && block != 'unblock'
    block_status
  end

  def active?
    !block?
  end

  def is_block?(name)
    block.present? && block == name
  end

  def block_key
    "#{BLOCK_PUSH_KEY}_#{self.path_with_namespace}"
  end

  def set_block_push_limit
    Rails.cache.set(block_key, BLOCK_PUSH_LIMIT)
  end

  def block_push_limit
    @block_push_limit ||= Rails.cache.get(block_key).to_i rescue 0
  end

  def del_block_push_limit
    Rails.cache.delete_multi(Array(block_key))
  end

  def out_of_block_push_limit?
    block? && block_push_limit <= 1
  end

  def block_relieve_key
    "BLOCK_RELIEVE_KEY_#{id}"
  end

  def set_block_relieve_limit(limit = 3)
    limit = 0 if limit < 0
    Rails.cache.set(block_relieve_key, limit)
  end

  def block_relieve_limit
    @block_relieve_limit ||= begin
                               count = Rails.cache.get(block_relieve_key) rescue nil
                               (count.presence || 3).to_i
                             end
  end

  def cancel_block!
    update_column(:block, 'unblock')
    del_block_push_limit
  end

  # G
  def space_quota
    2
  end

  # M
  def single_file_limit
    100
  end

  TOKEN_SECRET = Settings.gitskiff['git_password']

  def generate_sharedtoken(user_id, key_id, expires_at, action = 'download')
    user_id = 0 if user_id.blank?
    key_id = 0 if key_id.blank?
    str = "#{action}$#{self.id}$#{expires_at}$#{user_id}$#{key_id}"
    sigss = OpenSSL::HMAC.digest('SHA256', TOKEN_SECRET, str)
    b64_str = CGI.escape(Base64.strict_encode64(sigss))
    "#{expires_at}$#{user_id}$#{key_id}$#{b64_str}"
  end

  def validate_sharedtoken(token, action = 'download')
    token_arr = token.split('$')
    return nil if token_arr.length != 4
    expires_at = token_arr[0].to_i
    user_id = token_arr[1].to_i
    key_id = token_arr[2].to_i

    return nil if expires_at < Time.now.to_i
    return nil if token != generate_sharedtoken(user_id, key_id, expires_at, action)
    { user_id:, key_id:, expires_at: }
  end

  def generate_token(username, action = :download_code)
    expires_at = (Time.now + 3.day)
    str = "#{self.id}|#{expires_at.to_i}|#{username}|#{action}|#{SecureRandom.hex(2)}"
    token = Crypt.des_encrypt(TOKEN_SECRET, str)
    { token:, username:, expires_at: expires_at.iso8601 }
  end

  def validate_token(token)
    begin
      str = Crypt.des_decrypt(TOKEN_SECRET, token)
      arr = str.split('|')
      p_id = arr[0]
      expires_at = Time.at(arr[1].to_i)
      username = arr[2]
      action = arr[3]

      if expires_at > Time.now && p_id.to_i == self.id
        { token:, username:, expires_at: expires_at.iso8601, action: }
      else
        nil
      end
    rescue => ex
      nil
    end
  end

  def blaze_archive_enabled?
    Settings.blaze_archive.enabled
  end

  # example path = /liwen/gitos/repository/blazearchive/master.zip
  def blaze_archive_url(branch:, format: 'zip', archive_dir: '')
    path = "/#{path_with_namespace}/repository/blazearchive/#{branch}.#{format}"
    expires_in = (DateTime.now() + Settings.blaze_archive.expires.minutes).to_i
    key = Settings.blaze_archive.token
    data = "GET\n#{path}\n#{expires_in}"
    signature = OpenSSL::HMAC.digest('SHA256', key, data)
    signature = CGI.escape(Base64.strict_encode64(signature))
    encode_branch = CGI.escape(branch)
    path = "/#{path_with_namespace}/repository/blazearchive/#{encode_branch}.#{format}"
    archive_url = "#{path}?Expires=#{expires_in}&Signature=#{signature}"
    archive_url += "&Archive_dir=#{archive_dir}" if archive_dir.present?
    archive_url
  end

  def count_repo_size_key
    "count_repo_size_key_#{id}"
  end

  # Return repo size in megabytes
  # block this repo if repo size bigger than 5G
  def repo_size
    size = repo_info.repo_size rescue 0.1

    Rails.cache.fetch(count_repo_size_key, expires_in: 7.days) do
      RepoWorker.perform_async('count_repo_size', id)
    end

    size
  end

  def commit_size_key
    "count_commit_size_key_#{id}"
  end

  def commits_count
    repo_info.commits_count rescue 0
  end

  def files_count_key
    "count_files_key_#{id}"
  end

  def files_count
    repo_info.files_count rescue 0
  end

  def update_commits_count
    Rails.cache.fetch(commit_size_key, expires_in: 7.days) do
      RepoWorker.perform_async('commits_count', id)
    end
  end

  def update_files_count
    Rails.cache.fetch(files_count_key, expires_in: 7.days) do
      RepoWorker.perform_async('files_count', id)
    end
  end

  # | ------- | ---- | -------- | --------- | ------- | --- |
  def pack_time
    case repo_size
    when 0...10
      '<3s'
    when 10...100
      '<10s'
    when 100...500
      '<15s'
    when 500...1024
      '<30s'
    else
      '>60s'
    end
  end

  def refresh_repo_size_key
    "repo_#{id}_refresh_repo_size_key"
  end

  REFRESHING = 'refreshing'
  REFRESHED = 'refreshed'
  PENDING = 'pending'
  REPO_REFRESH_COOL_DOWN_TIME = 1.day
  REPO_REFRESH_COOL_DOWN_COUNT = 5

  def get_repo_refresh_status
    status = Rails.cache.read(refresh_repo_size_key)
    status.is_a?(Hash) ? status : { rest_count: REPO_REFRESH_COOL_DOWN_COUNT, status: PENDING }
  end

  def repo_size_refreshing?
    Rails.cache.exist?(refresh_repo_size_key) && get_repo_refresh_status[:status] == REFRESHING
  end

  def repo_size_refreshed?
    Rails.cache.exist?(refresh_repo_size_key) && get_repo_refresh_status[:status] == REFRESHED
  end

  def rest_refresh_count
    get_repo_refresh_status[:rest_count]
  end

  def repo_size_refreshed
    refresh_status = get_repo_refresh_status
    refresh_status[:status] = REFRESHED
    Rails.cache.write(refresh_repo_size_key, refresh_status, expires_in: repo_size_refresh_expires_in)
    namespace.used_space_refreshed(repo_id) if in_team? && namespace.respond_to?(:used_space_refreshed)
  end

  def repo_size_refresh
    refresh_status = get_repo_refresh_status
    rest_count = refresh_status[:rest_count]
    status = refresh_status[:status]

    if status != REFRESHING && rest_count > 0
      refresh_status = { rest_count: rest_count - 1, status: REFRESHING }
      expires_in = (PENDING == status) ? REPO_REFRESH_COOL_DOWN_TIME : repo_size_refresh_expires_in
      Rails.cache.write(refresh_repo_size_key, refresh_status, expires_in:)
      raw_repo_size_refresh
    end

    refresh_status
  end

  def raw_repo_size_refresh
    Rails.cache.delete(count_repo_size_key)
    Rails.cache.delete(namespace.repo_size_key) if in_team? && namespace.respond_to?(:repo_size_key)
    repo_size
  end

  def repo_size_refresh_cool_down_time
    expires_at = Rails.cache.send(:read_entry, refresh_repo_size_key, {}).try(:expires_at)
    return { hours: 0, minutes: 0 } unless expires_at

    time_seconds = Time.at(expires_at) - Time.now
    mm, _ss = time_seconds.divmod(60)
    hh, mm = mm.divmod(60)
    { hours: hh, minutes: mm }
  end

  def repo_size_refresh_expires_in
    expires_at = Rails.cache.send(:read_entry, refresh_repo_size_key, {}).try(:expires_at)
    expires_at = Time.at(expires_at) - Time.now if expires_at
    expires_at.to_i <= 0 ? 1 : expires_at
  end

  def update_contributors_count
    set_contributors_count
  end

  def update_lang_stats
    return if lang_stats.blank? && fork?

    Rails.cache.fetch(repo_lang_stats_key, expires_in: 1.day) do
      RepoWorker.perform_async('lang_stats', id)
    end
  end

  def repo_size_without_recount
    repo_info.repo_size rescue 0
  end

  def repo_fetch_key
    "repo_fetch_#{id}"
  end

  def repo_fetch_times_key
    "repo_fetch_times_#{id}"
  end

  def repo_fetch_jid_key
    "repo_fetch_jid_#{id}"
  end

  def repo_fetch_error_message_key
    "repo_fetch_error_message_#{id}"
  end

  def repo_lang_stats_key
    "repo_lang_stats_key_#{id}"
  end

  def record_fetch_times
    Rails.cache.incr(repo_fetch_times_key)
  end

  def fetch_times
    Rails.cache.get(repo_fetch_times_key).to_i
  end

  def fetch_jid
    Rails.cache.get(repo_fetch_jid_key)
  end

  def del_fetch
    Rails.cache.delete_multi([ repo_fetch_key, repo_fetch_times_key, repo_fetch_jid_key ])
  end

  def cancel_import
    if Sidekiq::Queue.new('remote_fetch').find_job(fetch_jid).try(:delete)
      del_fetch
      destroy if last_push_at.blank?
      destroyed?
    end
  end

  def import_state
    message = state = state_text = nil
    jid, times = fetch_jid, fetch_times

    if import_url.blank?
      nil
    elsif last_push_at.present? && jid.nil?
      state, state_text = 3, 'Import completed'

    elsif jid && times > 0
      state, state_text = 2, 'In progress'

    elsif jid || (persisted? && created_at + 1.minute > Time.now)
      state, state_text = 1, 'Waiting'

    else
      if errors.present?
        message = errors.full_messages.first
      else
        error_message = fetch_error_message
        fetch_error_messages = {
          'network_error'      => 'Code pull failed, please try again later',
          'account_error'      => 'Code pull failed, it may be due to insufficient account permissions or mismatched account passwords',
          'fetch_failed'       => 'Failed to pull code',
          'not_support_shallow' => 'Shallow repositories are not supported',
          'host_error'         => 'Repository import address is incorrect'
        }
        message = fetch_error_messages[error_message] if error_message.present?
        message ||= 'Failed to fetch code'

      end
      state, state_text = 4, 'Import failed'

    end

    { state:, state_text:, message: }
  end

  def repo_fetch_key_cache(url, jid = nil)
    Rails.cache.setex(repo_fetch_key, Gitskiff::GitalyClient.max_timeout, url)
    Rails.cache.setex(repo_fetch_times_key, Gitskiff::GitalyClient.max_timeout, 0)
    Rails.cache.setex(repo_fetch_jid_key, Gitskiff::GitalyClient.max_timeout, jid) if jid
  end

  def in_fetch
    @in_fetch ||= Rails.cache.get(repo_fetch_key)
  end

  def fetch_error_message
    Rails.cache.get(repo_fetch_error_message_key)
  end

  def set_fetch_error_message(message)
    code = if message =~ /Could not resolve host/im
             'network_error'
           elsif message =~ /Invalid username or password|could not read Username/im
             'account_error'
           elsif message == 'host_error'
             'host_error'
           elsif message.include?('did not send all necessary objects')
             'not_support_shallow'
           else
             'fetch_failed'
           end

    Rails.cache.setex(repo_fetch_error_message_key, Gitskiff::GitalyClient.max_timeout, code)
  end

  def del_fetch_error_message
    Rails.cache.delete_multi(Array(repo_fetch_error_message_key))
  end

  require_dependency 'repo_tag'

  def self.select_language_cache
    return [] unless RepoTag.table_exists?

    Rails.cache.fetch('repo_languages', expires_in: 1.month) do
      RepoTag.unscoped.languages_without_cache.order('"order" ASC, repos_count DESC').to_a
    end
  end

  def contributing
    return if empty_repo?
    cache_key = [ '@repo_contributing@', path_with_namespace, commit.id, I18n.locale ].join(':')
    Rails.cache.fetch(cache_key, expires_in: 1.week) do
      tree.contributing
    end
  rescue => e
    # use sentry here
    nil
  end

  def ticket_guidelines
    return if empty_repo?
    cache_key = [ '@repo_ticket_guidelines@', path_with_namespace, commit.id, I18n.locale ].join(':')
    Rails.cache.fetch(cache_key, expires_in: 1.week) do
      get_template('ticket_guidelines')
    end
  rescue => e
    # use sentry here
    nil
  end

  def member_limit_count
    1000
  end

  def left_member_count
    return @left_member_count if @left_member_count
    repo_user_ids = users_repos.pluck(:user_id).uniq
    @left_member_count = (member_limit_count - repo_user_ids.count)
  end

  def can_transfer_to?(namespace)
    true
  end

  def allow_change_private?(need_change)
    return true if users.count < 2
    return true if member_limit_count == -1 || (left_member_count >= 0 && belong_to_team?)
    if visibility_public? && [ PRIVATE.to_s, INTERNAL.to_s ].include?(need_change.to_s)
      return false if left_member_count < 0
      repo_owner = self.owner
      namespace = repo_owner.namespace
      user_ids = namespace.private_user_ids
      cur_user_ids = self.users.pluck(:id)
      return false if (cur_user_ids + user_ids).uniq.size > member_limit_count
    end
    true
  end

  def can_add_user?(user)
    return true unless !self.in_team? && self.visibility_private?
    user_id = user.is_a?(User) ? user.id : user
    namespace = self.owner.namespace
    user_ids = namespace.private_user_ids
    return false if user_ids.count >= member_limit_count && !user_ids.include?(user_id)
    true
  end

  def in_team?(current_team = nil)
    if current_team
      self.team_id.to_i > 0 && current_team.is_a?(Team) && self.team_id == current_team.id
    else
      self.team_id.to_i > 0
    end
  end

  def get_ticket_template_rule
    return nil if empty_repo?
    template_blob = self.tree.ticket_template || self.gitskiff_template_tree.ticket_template || self.template_tree.ticket_template
    self.repository.blob_at(commit.id, "#{template_blob.path}.rule") if template_blob.present?
  end

  def blank_tickets_disabled?
    return false if ticket_template_config.blank?

    ticket_template_config['blank_tickets_enabled'] == false
  end

  def ticket_template_config
    return unless ticket_template_file

    config_names = %w[config.yml config.yaml]
    config_hash = ticket_template_file[:ticket_templates]&.find { |item| item[:name].in?(config_names) }
    return if config_hash.blank? || config_hash[:content].blank?

    config = YAML.safe_load(config_hash[:content]) rescue nil
    return if config.blank? || !config.is_a?(Hash)

    config
  end

  def ticket_template_file
    template_file(:ticket)
  end

  def pull_request_template_file
    template_file(:pull_request)
  end

  def template_file(type = :ticket)
    repo, blank_template, path, names = get_repo_template_file(type)
    return unless repo

    Rails.cache.fetch(CacheKey.repo_template_file(type, repo.id, repo.last_push_at, repo.default_branch), expires_in: 1.day) do
      ticket_templates = names.to_a.map do |name|
        {
          name:,
          content: repo.repository.blob_at(repo.default_branch, "#{path}/#{name}").data
        }
      end
      data = {
        blank_ticket_template: blank_template,
        ticket_templates:,
        template_path: repo_tree_path(repo, "#{repo.default_branch}/#{path}")
      }
      if type == :pull_request
        data[:blank_pull_request_template] = data.delete(:blank_ticket_template)
        data[:pull_request_templates] = data.delete(:ticket_templates)
      end
      data
    end
  end

  def get_repo_template_file(type = :ticket)
    repo = self
    blank_template = get_template(type.to_s)
    path, names = repo_template_file(type)
    return special_templates_file(type) if blank_template.blank? && path.nil?

    [ repo, blank_template, path, names ]
  end

  def special_templates_file(type = :ticket)
    path = nil
    names = nil
    blank_template = nil
    repo = Repo.find_with_namespace("#{namespace.complete_path}/.gitskiff")
    if repo.present?
      path, names = repo.repo_template_file(type)
      blank_template = repo.get_template(type.to_s)
    end
    [ repo, blank_template, path, names ]
  end

  def repo_template_file(type = :ticket)
    return nil if empty_repo?

    Rails.cache.fetch(CacheKey.repo_template_file(type, id, last_push_at, default_branch), expires_in: 1.day) do
      find_names_lambda = lambda do |path|
        self.repository
          &.tree(self.default_branch, path)
          &.raw
          &.entries
          &.filter { |item| item.type == :blob }
          &.map(&:name)
          &.filter { |name| name =~ Gitskiff::Regex.template_file_suffix }
      end

      path_dir = type == :ticket ? 'TICKET_TEMPLATE' : 'PULL_REQUEST_TEMPLATE'

      path = ".gitskiff/#{path_dir}"
      names = find_names_lambda.call(path)
      return [ path, names ] if names.present?

      path = ".github/#{path_dir}"
      names = find_names_lambda.call(path)

      return [ path, names ] if names.present?

      nil
    end
  end

  def get_template(type)
    return nil if empty_repo?

    Rails.cache.fetch(CacheKey.repo_template(type, id, last_push_at, default_branch), expires_in: 1.day) do
      blob = case type
             when 'ticket'
               self.gitskiff_template_tree.ticket_template || self.github_template_tree.ticket_template || self.tree.ticket_template || self.template_tree.ticket_template
             when 'pull_request'
               self.gitskiff_template_tree.pull_request_template || self.github_template_tree.pull_request_template || self.tree.pull_request_template || self.template_tree.pull_request_template
             when 'ticket_guidelines'
               self.gitskiff_template_tree.ticket_guidelines || self.tree.ticket_guidelines || self.template_tree.ticket_guidelines
             end

      blob.try(:data)
    end
  rescue
    nil
  end

  def author
    creator
  end

  def find_service(list, name)
    list.find { |service| service.to_param == name }
  end

  def belong_to_team?
    in_team?
  end

  def resource
    return [ 'Team', team_id ] if belong_to_team?

    [ 'User', creator_id ]
  end

  def can_link_tickets(current_user)
    self.in_team? && self.team.member(current_user) ? self.team.tickets.where(repo_id: [ 0, self.id ]) : self.tickets
  end

  def filter_repo_path
    errors.add(:path, :exclusion) if Gitskiff::Validate.filter_repo_path.include?(path)
  end

  def can_assignee_users
    @can_assignee_users ||= begin
                              can_assignee_users = []
                              can_assignee_users += users
                              if in_team?
                                can_assignee_users += namespace.users
                              end
                              can_assignee_users.uniq
                            end
  end

  def can_assignee_users_with_cache
    @can_assignee_users ||= begin
                              can_assignee_users = []
                              can_assignee_users += users_with_cache
                              if in_team?
                                can_assignee_users += namespace.users_with_cache
                              end
                              can_assignee_users.uniq
                            end
  end

  def open_application?
    !!self.repo_info.try(:open_application)
  end


  def root_team?(team)
    self.namespace_id == team.id
  end

  def init_readme_content(getlocal, use_desc = true)
    getlocal ||= 'zh-CN'
    readme_template_path = "README_TEMPLATE.#{getlocal}.md"
    content_text = File.read(File.join(Rails.root.to_s + '/.gitskiff', readme_template_path))
    content_text.sub!('REPO_NAME', name)
    content_text.sub!(/\{([\u4e00-\u9fa5]|.|\n|\r)*?\}/, description) if description.present? && use_desc
    content_text
  end

  def init_team_readme_content
    readme_template_path = 'TEAM_README_SAMPLE.md'
    content_text = File.read(File.join(Rails.root.to_s + '/.gitskiff', readme_template_path))
    content_text.sub!('REPO_PATH', Repo.url_to_repo(path_with_namespace))
    content_text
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

  def async_git_gc(prune_expire)
    return if git_gc_locked?

    GitGcUserTriggerWorker.perform_async(id, prune_expire)

    on_repo_after_git_gc
  end

  def redis_cratos
    Gitskiff::Application.config.redis_cratos
  end

  def git_gc_lock
    size = repo_info.repo_size.to_i
    created_at = Time.now
    finish_at = created_at + [ size * 0.25, 30 ].max
    redis_cratos.set(git_gc_key, "#{created_at.iso8601},#{finish_at.iso8601}", ex: Gitskiff::GitalyClient.max_timeout, nx: true)
  end

  def git_gc_created_at
    return unless value = redis_cratos.get(git_gc_key)
    Time.parse(value.split('.').first)
  rescue ArgumentError
    ttl = redis_cratos.ttl(git_gc_key).to_i
    Time.now - Gitskiff::GitalyClient.max_timeout - ttl
  end

  def git_gc_finish_at
    return unless value = redis_cratos.get(git_gc_key)
    Time.parse(value.split(',').last)
  rescue ArgumentError
    ttl = redis_cratos.ttl(git_gc_key).to_i
    Time.now - Gitskiff::GitalyClient.max_timeout - ttl
  end

  def git_gc_unlock
    redis_cratos.del(git_gc_key)
  end

  def git_gc_locked?
    !!redis_cratos.get(git_gc_key)
  end

  alias_method :in_git_gc?, :git_gc_locked?

  def allowed_cancel_git_gc
    had_past_5_min = Gitskiff::GitalyClient.max_timeout - 5.minutes.to_i
    redis_cratos.ttl(git_gc_key).to_i < had_past_5_min
  end

  def git_gc_key
    "git_gc_#{id}"
  end

  def fetch_lfs(user_id, authenticated_url)
    LfsFetchWorker.perform_async(id, user_id, authenticated_url)
  end

  def owner_path
    in_team? ? namespace.path : owner.namespace.path
  end

  def team_forbids?(action)
    return false if visibility_public?
    return false unless in_team?
    !namespace.send("#{action}_push_pull?")
  end

  def is_paid_team_repo?
    in_team?
  end

  # local or remote fetch succeed
  def after_fetch_succeed(refs_changed: true)
    del_fetch
    del_fetch_error_message
    if refs_changed
      update(last_activity_at: Time.now, last_push_at: Time.now)
    else
      update(last_activity_at: Time.now)
    end

    reload_repository
    return if repository.empty?

    update_default_branch
    update_lang_stats
    set_contributors_count
    repository.expire_cache
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_exists_cache
    repository.copy_gitattributes(get_default_branch)
    save_readme
    update_files_count
    update_commits_count
    async_update_size
    set_forbid_force_push
  end

  def expire_repo_cache
    reload_repository
    return if repository.empty?
    repository.expire_cache
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_exists_cache
  end

  def set_forbid_force_push
    return unless forbid_force_push
    return update_column(:forbid_force_push, false) unless is_paid_team_repo?
    entries = { 'receive.denyNonFastForwards' => forbid_force_push }
    repository.set_config(entries)
  end

  # local fetch failed
  def after_fetch_failed(message, times = 3)
    return if fetch_times < times

    set_fetch_error_message(message)
    del_fetch
  end

  def public_validate
    return unless visibility_changed?
    valid_values = in_team? ? [ 'private', 'public', 'internal' ] : [ 'private', 'public' ]
    self.visibility = :private unless valid_values.include?(visibility)
  end

  def check_empty_repo
    self.errors.add(:base, 'Empty repository cannot be set as public repository') if repository.empty?
  end

  def public_rejected?
    self.repo_public_application&.rejected?
  end

  def collaborator_url
    if in_team?
      "#{Gitskiff.config.gitskiff.url}/#{namespace.path}/dashboard/members"
    else
      "#{Gitskiff.config.gitskiff.url}/profile/collaborators"
    end
  end

  def set_contributors_count
    count = repository.contributors.count
    repo_info.update_column(:contributors_count, count)
  end

  def readonly_items_under_branch(branch)
    readonly_items.where(branch:)
  end

  def clean_readonly_items
    readonly_items.destroy_all
  end

  def clean_readonly_items_under_branch(branch)
    readonly_items_under_branch(branch).destroy_all
  end

  def remove_readonly_item_under_branch(branch, path)
    readonly_items_under_branch(branch).find_by_path!(path).destroy
  end

  def clean_branch_ticket_refs(branch)
    clean_tickets = tickets.where(branch: "refs/heads/#{branch}")
    clean_tickets.each { |ticket| ticket.branch = nil }
    Ticket.add_operate_log_with(clean_tickets)
    clean_tickets.update_all(branch: nil)
  end

  def path_readonly?(branch, path)
    return false unless paid_team_and_can_readonly?
    path = handle_readonly_args(branch, path)
    ReadonlyItem.path_readonly?(@exist_readonly_items, path)
  end

  def dir_path_include_readonly?(branch, dir_path)
    return false unless paid_team_and_can_readonly?
    dir_path = handle_readonly_args(branch, dir_path)
    ReadonlyItem.dir_path_include_readonly?(@exist_readonly_items, dir_path)
  end

  def handle_readonly_args(branch, path)
    build_exist_readonly_items(branch)
    handle_readonly_path(path)
  end

  def build_exist_readonly_items(branch)
    @exist_readonly_items ||= readonly_items_under_branch(branch)
  end

  def handle_readonly_path(path)
    path_is_dir = path.last == '/'
    path = Gitskiff::Git::PathHelper.normalize_path!(path)
    path_is_dir ? "#{path}/" : path
  end

  def exist_deploy_key_id?(deploy_key_id)
    deploy_keys_repo(deploy_key_id).present?
  end

  def insert_deploy_key_id(deploy_key_id)
    deploy_keys_repos.create!(deploy_key_id:)
  end

  def delete_deploy_key(deploy_key_id)
    deploy_keys_repo(deploy_key_id).try(:delete)
  end

  def deploy_keys_repo(deploy_key_id)
    deploy_keys_repos.find_by_deploy_key_id(deploy_key_id)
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
      if (self.recomm? || self.category_id != 0) && self.root_id.blank? && self.visibility_public?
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

  def update_branches_type
    protected_branches.each do |protected_branch|
      next unless protected_branch.protected?
      next if protected_branch.current_protection_rule.present?
      protected_branch.set_to_normal
    end
  end

  def ticket_close_comment(current_user)
    (self.team.blank? || !self.team.has_member?(current_user)) && !self.ticket_comment
  end

  def self.exists_same_path_with_namespace?(namespace_id, path)
    return if path.blank?
    exists?([ 'namespace_id = ? and path_new = ?', namespace_id, path.to_s ])
  end

  def self.exists_same_path_with_name?(namespace_id, name)
    return if name.blank?
    exists?([ 'namespace_id = ? and name_new = ?', namespace_id, name.to_s ])
  end

  def self.can_update_path_with_namespace?(namespace_id, path, repo_id)
    return if path.blank?
    # exist_same_path_repos = where('namespace_id = ? and path_new = ?', namespace_id, path.to_s)
    # (exist_same_path_repos.pluck(:id) - [repo_id.to_i]).count > 0
    where('namespace_id = ? and path_new = ?', namespace_id, path.to_s).where.not(id: repo_id.to_i).exists?
  end

  def self.can_update_path_with_name?(namespace_id, name, repo_id)
    return if name.blank?
    # exist_same_name_repos = where('namespace_id = ? and name_new = ?', namespace_id, name.to_s)
    # (exist_same_name_repos.pluck(:id) - [repo_id.to_i]).count > 0
    where('namespace_id = ? and name_new = ?', namespace_id, name.to_s).where.not(id: repo_id.to_i).exists?
  end

  def members_info
    expose_attributes = %w[id name username email state created_at]
    users.map do |user|
      user.attributes.slice(*expose_attributes).merge('name' => user.nickname(user, team), 'avatar_url' => user.avatar_url)
    end
  end

  def members
    users_repos
  end

  def rime_id
    "R#{id}"
  end

  def async_update_size
    raw_repo_size_refresh
  end

  def default_review_rule
    find_rule_proc = -> {
      self.pr_review_rules.find_by(default: true) || init_default_review_rule(true)
    }

    @default_review_rule ||= find_rule_proc.call
  end

  # assigners: [{user_id: 1, assign_type: :asign}]
  # testers:   [{user_id: 1, assign_type: :test}]
  def update_reviewer(assigners, testers, assign_num, test_num, api_reviewers: nil, api_review_num: 0)
    ActiveRecord::Base.transaction do
      assigns = self.default_assigns
      assigns.destroy_all

      assigns_info = [ assigners, testers, api_reviewers ].flatten.compact
      if default_review_rule.present?
        assigns_info.each { |item| item[:pr_review_rule_id] = default_review_rule.id  }
        default_review_rule.update!(review_condition: assign_num, test_condition: test_num)
      end

      self.repo_pr_assigns.create(assigns_info)

      self.repo_info.update(
        pr_assign_num: assign_num,
        pr_test_num: test_num,
        pr_api_review_num: api_review_num,
      )
    end
  rescue StandardError => e
    Gitskiff::AppLogger.error "Update reviewer error[#{id}]: #{e.message}"
  end

  def update_api_reviewer(users, mini_num)
    assigns = self.default_assigns

    if default_review_rule
      users.each { |item| item[:pr_review_rule_id] = default_review_rule.id }
      default_review_rule.update!(api_review_condition: mini_num)
    end

    assigns.api_reviewers.destroy_all
    self.repo_pr_assigns.create([ users ].flatten)

    self.repo_info.update(pr_api_review_num: mini_num)
  rescue StandardError => e
    Gitskiff::AppLogger.error "Update reviewer error[#{id}]: #{e.message}"
  end

  def is_team_open_repo?(user)
    user_id = user.id
    cache_key = "repo_#{id}_user_#{user_id}"
    Rails.cache.fetch(cache_key, expires_in: 1.minutes) do
      if has_member?(user)
        return true
      elsif in_team?
        return !!namespace.member(user)
      end
      false
    end
  end

  def allow_push?(user, branch_name = nil)
    branch = fetch_protected_branch_by_name(branch_name) if branch_name

    return false if branch&.is_readonly?
    if branch&.protected?
      return false unless branch.really_protected_allow_push?(user)
    end
    can?(user, :push_code, self) && match_branch_rule?(user, branch_name)
  end

  def branch_divergences(source_branch, target_branch = default_branch)
    source_commit_sha = repository.find_branch(source_branch).target
    target_commit_sha = repository.find_branch(target_branch).target

    diverging_commit_counts = repository.diverging_commit_counts(target_commit_sha, source_commit_sha)
    { behind: diverging_commit_counts[0], ahead: diverging_commit_counts[1] }
  end

  def merge_base_commit(source_branch, target_branch = default_branch)
    source_commit_sha = repository.find_branch(source_branch).target
    target_commit_sha = repository.find_branch(target_branch).target
    repository.raw_repository.merge_base(source_commit_sha, target_commit_sha)
  end

  def rebuild_branch_by_merge_base(current_user, branch_name)
    ref = merge_base_commit(branch_name)
    repository.rm_branch(branch_name, current_user)

    if ref.blank? || (commit = repository.commit(ref)).blank?
      return { error: 'Starting point does not exist' }
    end

    rebuild_branch = repository.add_branch(branch_name, current_user, commit.id)
    { rebuild_branch: }
  end

  def can_discard_and_sync?(current_user, branch_name)
    can?(current_user, :push_code, self) && !branch_name.in?(protected_branches.can_not_write.pluck(:name))
  end

  def team_web_url
    if team_id > 0
      "#{Settings.gitskiff.team_web_with_protocol}/#{namespace.path}"
    else
      Settings.gitskiff.host_with_protocol
    end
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

  def default_reviewers_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.default_reviewers_cache_key(id), User) do
      default_reviewers.ids
    end
  end

  def default_testers_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.default_testers_cache_key(id), User) do
      default_testers.ids
    end
  end

  def latest_release_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.latest_release(id), Release, blank_data: nil) do
      releases.recent.first&.id
    end
  end

  def really_protected_branches_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.really_protected_branches_list(id), ProtectedBranch) do
      protected_branches.really_protected.ids
    end
  end

  def can_assignee_user_ids
    users_proc = -> do
      repo_user_ids = self.users_repos.pluck(:user_id)
      repo_user_ids.uniq
    end

    @can_assignee_users ||= users_proc.call
  end

  # override by premium
  def verified_ip?
    true
  end

  # override by premium
  def legal_ip?(login_ip_first)
    true
  end

  # --- Callbacks migrated from RepoObserver ---

  def on_repo_before_save
    self.can_comment ||= false
    self.block = 'unblock' if block.blank?
  end

  def on_repo_after_create
    RepoInfo.create(repo_id: id)
  end

  def on_repo_after_update
    if path_changed?
      page.try(:delete_page)
    end

    if namespace_id_changed?
      page.try(:delete_page)
    end

    if team_id_changed?
      pull_requests.update_all(team_id:)
      RepoTransferService.new.handle_repo_relations(self, team_id_was)
    end

    if path_with_namespace_changed?
      begin
        Teams::Admin::LfsService.new.rename_repo_path(id, path_with_namespace, old_path_with_namespace)
      rescue ::Teams::Admin::LfsAdapterService::NotSupportLfsTicket => e
        Gitskiff::AppLogger.error "Transfer repo call back /api/lfs/storage/repos/#{id}/rename failed, error: #{e.message}"
      end
      RepoTransferService.new.handle_repo_wiki_relations(self)
    end

    repo_record_path_history

    repo_delete_cache

    if block_changed?
      if block?
        if too_big?
          set_block_push_limit
        elsif is_block?('off_dcma')
          children.update_all(block: 'off_dcma')
        end

        if page
          page.block_page(Gitskiff::SafeRequestStore.store[:current_user]&.id, block)
        end
      else
        del_block_push_limit
        children.update_all(block: 'unblock') if block_was == 'off_dcma'
      end
    end

    if visibility_changed?
      if in_team? && operator.present?
        TeamLog.add_log(
          operator, self, team, TeamLog.public_change(visibility),
          path_with_namespace, public_state_name
        )
      end
    end

    if in_team? && path_changed? && operator.present?
      path_changes = changes['path'].presence || []
      namespace_path = namespace.path
      TeamLog.add_log(
        operator, self, team, TeamLog::CHANGE_REPO_PATH,
        "#{namespace_path}/#{path_changes.first} -> #{namespace_path}/#{path_changes.last}",
        public_state_name
      )
    end

    if forbid_force_push_changed?
      entries = { 'receive.denyNonFastForwards' => forbid_force_push }
      repository.set_config(entries)
    end

    repo_delete_raw_cache_file if visibility_changed? && !visibility_public?
  end

  def on_repo_after_destroy
    dependent_destroy_tickets_observer
    dependent_destroy_milestones_observer
    repo_update_forks_count

    Gitskiff::SafeRequestStore.store[:request_source] = :auto_trigger
    PullRequest.where(source_repo: id, state: 'opened').each do |pr|
      pr.updated_by_id = operator.id if operator.present?
      pr.close
    end
    repository.remove
    repo_delete_raw_cache_file
    repo_delete_cache

    EventCreateService.destroy_repo(self, operator.id) if operator.present?

    Rails.logger.info("Repo \"#{name_with_namespace}\" was removed")

    if operator.present? && in_team?
      TeamLog.add_log(
        operator, self, team, TeamLog::DELETE,
        path_with_namespace, public_state_name
      ) rescue nil
    end

    UserNotification.with_repo(self).where('target_type NOT IN (?)', %w[PullRequest Ticket TransferConfirm]).delete_all

    LfsCleanWorker.perform_async(id, path_with_namespace, owner_path) if in_team?

    ResourcePathHistories::RepoPathHistory.disable_repo(id, namespace&.path, path, true) rescue Gitskiff::AppLogger.warn 'Recording repo path history unsuccessful when deleting repo.'
  end

  def on_repo_commit
    prev_changes = previous_changes
    if transaction_include_any_action?([ :update ])
      if prev_changes.has_key?(:namespace_id)
        send_move_instructions
        after_namespace_id = prev_changes[:namespace_id][1] rescue nil
      end
      fields = prev_changes.keys.join(',')
      if prev_changes.has_key?(:last_push_at)
        RepoChangeRecord.create(action: RepoChangeRecord::UPDATE_LAST_PUSH_AT, repo_id: id, fields:)
      elsif (prev_changes.keys & [ 'parent_id', 'root_id', 'forks_count' ]).present?
        RepoChangeRecord.create(action: RepoChangeRecord::UPDATE_RECORD, repo_id: id, fields:, baidu_opt: RepoChangeRecord::UPDATE_MiNOR_INFO) unless RepoChangeRecord.search_code_exist?(id)
      else
        RepoChangeRecord.create(action: RepoChangeRecord::UPDATE_RECORD, repo_id: id, fields:)
      end

      if (prev_changes.keys & %w[visibility team_id]).present? && namespace.present?
        namespace.expire_repo_ids_cache if namespace.respond_to?(:expire_repo_ids_cache)
      end

      repo_record_path_history
      repo_remove_public_apply(prev_changes)
    elsif transaction_include_any_action?([ :destroy ])
      leave_pool_repository

      RepoChangeRecord.create(action: RepoChangeRecord::DELETE_RECORD, repo_id: id)
      UserChangeRecord.create(action: UserChangeRecord::CREATE_OR_DESTROY_REPO, user_id: creator_id) unless namespace&.type == 'Team'
      GitApiWorker.perform_async('delete_events_by_repo', id, Time.current.to_s)
      namespace.expire_repo_ids_cache if namespace.present? && namespace.respond_to?(:expire_repo_ids_cache)
    elsif transaction_include_any_action?([ :create ])
      repo_create_statistics
      UserChangeRecord.create(action: UserChangeRecord::CREATE_OR_DESTROY_REPO, user_id: creator_id) unless namespace&.type == 'Team'

      namespace.expire_repo_ids_cache if namespace.present? && namespace.respond_to?(:expire_repo_ids_cache)
      Repo.incr_total_count
    end
    repo_blocked_notify
  end

  def on_repo_after_clear
    repository.expire_cache
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_default_branch_cache
    repository.expire_size_cache
    repository.expire_exists_cache
    expire_fragment "#{parent_id}_forked_count" if fork?

    if in_team?
      TeamLog.add_log(
        operator, self, team, TeamLog::CLEAR,
        path_with_namespace, public_state_name
      )
    end

    EventCreateService.clear_repo(self, operator.id)

    LfsCleanWorker.perform_async(id, path_with_namespace, owner_path) if in_team?
  end

  def on_repo_after_git_gc
  end

  def repo_update_forks_count
    root = self.root
    return unless root
    count = root.descendants.count
    root.update_column(:forks_count, count)
  end

  def repo_delete_cache
    keys = []
    locale_list = I18n.available_locales
    usernames = users.pluck(:username)
    locale_list.each do |l|
      usernames.each do |username|
        keys << "views/user-community-sidebar-#{username}-#{l}"
        keys << "views/user-community-sidebar-#{username}-#{l}-public"
      end
    end
    Rails.cache.delete_multi(Array(keys)) if keys.any?
  end

  def repo_delete_raw_cache_file
    raw_path = "#{Gitskiff.config.gitskiff.raw_cache_path}/#{path_with_namespace}"
    FileUtils.rm_rf(raw_path) if Dir.exist?(raw_path)
  end

  def dependent_destroy_milestones_observer
    if in_team?
      repo_milestone_refs.destroy_all
    else
      milestones.each { |m| m.destroy }
    end
  end

  def dependent_destroy_tickets_observer
    RepoTransferService.new.grafting_tickets_tree(self)
    if destroyed_without == :ticket && in_team?
      tickets.update_all(repo_id: 0)
    else
      tickets.destroy_all
    end
  end

  def repo_blocked_notify
    if previous_changes.has_key?(:block) && block? && !ban_blocked_notify
      Notify.delay.repo_was_block(id)
    end
  end

  def repo_record_path_history
    return unless ResourcePathHistories::RepoPathHistory.is_enable_redirect_repo?(id)

    history_paths = repo_set_history_paths
    ResourcePathHistories::RepoPathHistory.record_repo_paths(history_paths)
  rescue => e
    Gitskiff::AppLogger.warn "Recording repo path history unsuccessful. #{e.message}"
  end

  def repo_set_history_paths
    prev_changes = previous_changes
    previous_space_path = repo_prev_space_path(prev_changes)
    previous_repo_path_val = repo_prev_repo_path(prev_changes)

    history_paths = []
    if previous_space_path.present? && previous_repo_path_val.present?
      history_paths << { repo_id: id, belongs_namespace_path: previous_space_path, used_path: previous_repo_path_val }
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: path }
    elsif previous_space_path.present?
      history_paths << { repo_id: id, belongs_namespace_path: previous_space_path, used_path: path }
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: path }
    elsif previous_repo_path_val.present?
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: previous_repo_path_val }
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: path }
    end
    history_paths
  end

  def repo_prev_repo_path(prev_changes)
    return '' if prev_changes.nil? || !prev_changes.has_key?(:path)
    previous_path = prev_changes[:path]&.first
    current_path = prev_changes[:path]&.last
    (previous_path.present? && previous_path != current_path) ? previous_path : ''
  end

  def repo_prev_space_path(prev_changes)
    return '' if prev_changes.nil? || !prev_changes.has_key?(:namespace_id)
    previous_space_id = prev_changes[:namespace_id]&.first&.to_i
    space_id = prev_changes[:namespace_id]&.last&.to_i
    return Namespace.find_by(id: previous_space_id)&.path if previous_space_id > 0 && previous_space_id != space_id
    ''
  end

  def repo_remove_public_apply(prev_changes)
    if prev_changes.keys.include?('visibility') && prev_changes.fetch('visibility', []).last != 'public'
      repo_public_application.destroy if repo_public_application.present? && repo_public_application.pending?
    end
  rescue => e
    # use sentry here
  end

  def repo_create_statistics
    ActiveRecord::Base.transaction do
      repo_update_forks_count

      if parent.present?
        EventCreateService.fork_repo(self, creator_id)
        if in_team?
          TeamLog.add_log(
            operator, self, team, TeamLog::FORK,
            path_with_namespace, public_state_name
          )
        end
        UserStatistic.fork_statistics_add(root_repo.team_id, root_id)
        RepoStatistic.fork_statistics_add(root_repo.team_id, root_id)
        Rails.logger.info("#{owner&.name} forked repo \"#{parent.name_with_namespace}\"")
        return
      end
      EventCreateService.create_repo(self, creator_id)

      repo_delete_cache
      keys = []
      keys << "views/#{creator.id}_followers_starred_following_watched"
      keys << "views/#{creator.id}_followers_starred_following_watched_dashboard"
      Rails.cache.delete_multi(Array(keys))

      Rails.logger.info("#{owner.name} created a new repo \"#{name_with_namespace}\"")
      if in_team?
        TeamLog.add_log(
          creator, self, team, TeamLog::CREATE,
          path_with_namespace, public_state_name
        )

        ResourceStatistic.resource_statistics_add(team_id, 'repo')
      end
    end
  end
end
