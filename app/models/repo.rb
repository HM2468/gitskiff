# encoding: utf-8

# == Schema Information
#
# Table name: repos(Repositories)
#
#  id                 :integer          not null, primary key
#  archived           :boolean          default(FALSE), not null
#  bits               :integer          default(831), not null
#  come_from          :string
#  default_branch     :string
#  description        :text
#  disk_path          :string(540)
#  forks_count        :integer          default(0)
#  homepage           :string
#  import_url         :string           default("")
#  lang_stats         :text
#  last_activity_at   :datetime
#  last_push_at       :datetime
#  min_pr_reviewers   :integer          default(1), not null
#  name               :string
#  name_new           :string
#  path               :string
#  path_new           :string
#  pr_merge_option    :string           default("merge"), not null
#  repo_size          :integer          default(0), not null
#  storages           :string
#  type               :string(64)
#  visibility         :string(16)       default("public"), not null
#  webhook_count      :integer          default(0), not null
#  created_at         :datetime
#  updated_at         :datetime
#  creator_id         :integer
#  lang_id            :integer          default(0)
#  namespace_id       :integer
#  parent_id          :integer          default(0), not null
#  pool_repository_id :bigint(8)
#  root_id            :integer
#  team_id            :integer          default(0), not null
#
# Indexes
#
#  idx_repos_bits                                    (bits)
#  idx_repos_created_parent                          (created_at,parent_id)
#  idx_repos_creator                                 (creator_id)
#  idx_repos_disk_path                               (disk_path)
#  idx_repos_import_url                              (import_url)
#  idx_repos_ns                                      (namespace_id)
#  idx_repos_ns_created                              (namespace_id,created_at)
#  idx_repos_parent_created                          (parent_id,created_at)
#  idx_repos_parent_visibility_lang_id_last_push_at  (parent_id,visibility,lang_id,last_push_at)
#  idx_repos_parent_visibility_last_push_at          (parent_id,visibility,last_push_at)
#  idx_repos_path_ns_ci                              (namespace_id, lower((path)::text))
#  idx_repos_pool_repository_id                      (pool_repository_id)
#  idx_repos_root_id_created                         (root_id,created_at)
#  idx_repos_team                                    (team_id)
#  idx_repos_type                                    (type)
#  uq_repos_ns_name_new                              (namespace_id,name_new) UNIQUE
#  uq_repos_ns_path_new                              (namespace_id,path_new) UNIQUE
#  uq_repos_path_ns                                  (path,namespace_id) UNIQUE
#

class Repo < ActiveRecord::Base
  self.inheritance_column = :type

  # Rails adds no type condition to the STI base class, so system repos such as
  # KnowledgeBase would otherwise surface in every Repo query. Matching on the
  # allowed types rather than excluding 'KnowledgeBase' keeps the legacy rows
  # whose type is NULL, which a NOT IN comparison would silently drop.
  default_scope { where(type: [ nil, 'Repo' ]) }

  serialize :lang_stats, coder: LangStatsCoder

  extend Gitskiff::PathAdapter
  include Gitskiff::PathAdapter
  include RepoUrl
  include NullableTeam
  include StoragesAndDiskPath


  include Gitskiff::Utils::StrongMemoize
  include Gitskiff::Routes.url_helpers
  include PunditCan
  include RepoCounterCache
  include Bitfields

  # Functional concern modules
  include RepoGitRepository
  include RepoBranches
  include RepoFork
  include RepoMembership
  include RepoImport
  include RepoSizeStats
  include RepoGitGc
  include RepoToken
  include RepoPathNamespace
  include RepoBranchProtectionPolicies
  include RepoReadonlyItems
  include RepoAccessLog
  include RepoDeployKeys

  bitfield :bits, 2 ** 0 => :squash_enabled,
                  2 ** 1 => :rebase_enabled,
                  2 ** 2 => :fork_enabled,
                  2 ** 3 => :pr_enabled,
                  2 ** 4 => :wiki_enabled,
                  2 ** 5 => :issue_enabled,
                  2 ** 6 => :forbid_force_push,
                  2 ** 7 => :readonly_enabled,
                  2 ** 8 => :web_edit_enabled,
                  2 ** 9 => :pr_close_issue_enabled

  attr_accessor :relation, :namespace_path, :operator, :request, :action,
                :oauth2_import_url, :skip_path_format, :transfer_skip_validate,
                :destroyed_without, :branch_model

  # Relations
  belongs_to :creator, foreign_key: 'creator_id', class_name: 'User'
  belongs_to :namespace
  belongs_to :parent, class_name: 'Repo'
  belongs_to :root, class_name: 'Repo'
  belongs_to :team, class_name: 'Team', optional: true
  belongs_to :pool_repository

  # service
  has_many :hooks,             class_name: 'WebHook',      dependent: :destroy
  has_many :notify_deliveries, class_name: 'NotifyDelivery', foreign_key: :repo_id, dependent: :destroy
  has_one :wiki_space, foreign_key: 'repo_id', dependent: :destroy
  has_one :last_event, -> { order('events.created_at DESC') }, class_name: 'Event', foreign_key: 'repo_id'
  has_many :releases, dependent: :destroy
  has_many :user_pinned_repos, dependent: :destroy
  has_many :events
  has_many :repo_statistics, dependent: :destroy
  has_many :user_statistics, dependent: :destroy
  has_many :pull_requests, dependent: :destroy
  has_many :pulled_requests, foreign_key: 'source_repo', class_name: 'PullRequest'
  has_many :issues, class_name: 'Ticket', foreign_key: :repo_id
  has_many :repo_members, dependent: :destroy
  has_many :branch_protection_policies,     dependent: :destroy
  has_many :branch_protection_targets,      through: :branch_protection_policies, source: :targets
  has_many :branch_protection_exceptions,   through: :branch_protection_policies, source: :exceptions
  has_many :branch_protection_policy_members, through: :branch_protection_policies, source: :members
  has_many :children, foreign_key: 'parent_id', class_name: 'Repo'
  has_many :descendants, foreign_key: 'root_id', class_name: 'Repo'
  has_many :repo_key_refs, dependent: :destroy
  has_many :deploy_keys, through: :repo_key_refs
  has_many :enabled_deploy_keys, -> { where('"repo_key_refs".enabled = 1') }, through: :repo_key_refs, source: :deploy_key
  has_many :gpg_signatures, dependent: :delete_all
  has_many :labels, dependent: :destroy
  has_many :attach_files, foreign_key: 'repo_id', dependent: :destroy
  has_many :repo_contributions, dependent: :delete_all
  has_many :readonly_items, dependent: :destroy
  has_many :pr_reviews, dependent: :destroy
  has_many :pr_reviewers, class_name: 'PrReviewer'
  has_many :path_histories, class_name: 'ResourcePathHistories::RepoPathHistory'
  has_one :latest_release, -> { order(:release_type).order(id: :desc) },
          class_name: 'Release', foreign_key: :repo_id, dependent: :destroy
  has_one :repo_pr_statistic, dependent: :destroy
  has_many :branches, dependent: :destroy
  has_one :push_config, class_name: 'RepoPushConfig', dependent: :destroy
  delegate :name, to: :owner, allow_nil: true, prefix: true
  delegate :name, to: :lang, allow_nil: true, prefix: true
  delegate :name, to: :namespace, allow_nil: true, prefix: true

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
  validates_uniqueness_of :name, scope: :namespace_id, if: -> { name_changed? || namespace_id_changed? }
  validates_uniqueness_of :path, scope: :namespace_id, if: -> { path_changed? || namespace_id_changed? }
  validates :import_url, allow_blank: true,
            url: {
              format: URI.regexp(%w[http https git]),
              allow_forbidden_host: false,
              allow_internal: true
            }, length: { maximum: 191 },
            if: -> { import_url_changed? }

  validate :repo_path_validate, if: -> { path_changed? }
  validate :repo_path_new_validate, if: -> { path_new_changed? }
  validate :public_validate
  validate :check_empty_repo, if: -> { visibility_changed? && visibility_public? && !new_record? }

  before_validation :sync_name_new, if: :name_changed?
  before_validation :sync_path_new, if: :path_changed?
  # Same-transaction as the repo INSERT: a repo must never exist without an owner membership.
  after_create :create_owner_membership
  after_update :on_repo_after_update
  after_update :invalidate_route_constraint_cache, if: -> { path_changed? || namespace_id_changed? }
  after_destroy :on_repo_after_destroy
  after_destroy :invalidate_route_constraint_cache
  after_commit :on_repo_commit

  # Scopes
  scope :in_namespace, ->(namespace) { where(namespace_id: namespace) }
  scope :created_by, ->(user) { where(creator_id: user.id) }
  scope :joined_by, ->(user) { where(creator_id: user.is_a?(User) ? user.id : user) }
  scope :not_fork, -> { where('repos.parent_id=0') }
  scope :forked_but_parent_not_in, ->(team) { where('"repos".parent_id > 0 AND "repos".team_id = ?', team.id).joins("INNER JOIN \"repos\" parent ON (repos.parent_id = parent.id AND parent.team_id != #{team.id})") }
  scope :forked, -> { where('repos.parent_id != 0') }
  scope :fork_from, ->(id) { where('parent_id > 0 AND parent_id = ?', id) }
  scope :in_team, ->(team_id) { where(team_id:) }
  scope :archived, -> { where(archived: true) }
  scope :unarchived, -> { where(archived: false) }

  enum :visibility,      { private: 'private', public: 'public', internal: 'internal' }, prefix: :visibility
  enum :pr_merge_option, { merge: 'merge', squash: 'squash', rebase: 'rebase' },        prefix: :merge_option

  class << self
    def dropdown_filter
      repos = self
      repos.order('CASE WHEN "repos".parent_id = 0 THEN 2 ELSE 3 END, "repos".name')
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
  end

  alias_method :to_param, :path_with_namespace

  def sync_name_new
    self.name_new = name
  end

  def sync_path_new
    self.path_new = path
  end

  def concurrence_quota
    ENV.fetch('REPO_CONCURRENCY_QUOTA', 5).to_i
  end

  def display_content(method)
    send(method)
  rescue => e
    Gitskiff::AppLogger.error "repo display_#{method} has error: #{e.message}"
    send(method)
  end

  def pull_request_with_iid(iid)
    PullRequest.find_by_repo_iid(id, iid)
  end

  def pull_request_with_id(iid)
    PullRequest.find_by_repo_id(id, iid)
  end

  def can_add_attach?
    team_scoped? || repo_category_tags.present?
  end

  def releases_count
    @releases_count ||= Rails.cache.fetch([ self.id, '@count@', :releases ].join(':')) do
      self.releases.count
    end
  end

  def wiki_count
    return 0 unless wiki = wiki_space&.wiki
    return 0 unless wiki.exists?

    Rails.cache.fetch([ 'wiki_count', self.id, wiki.commit.short_id ].join(':'), expires_in: 1.week) do
      wiki.pages.select { |page| page.title != '.keep' }.count
    end
  rescue
    0
  end

  def send_move_instructions
    [ owner ].compact.each do |user|
      EventBus.publish(
        'system.repo_moved',
        actor:    nil,
        subject:  nil,
        metadata: { 'user_id' => user.id }
      )
    end
  end

  def team_internal?
    visibility_internal? || visibility_private?
  end

  def public_validate
    return unless visibility_changed?

    valid_values = team_scoped? ? self.class.visibilities.keys : %w[private public]
    self.visibility = 'private' unless valid_values.include?(visibility)
  end

  def check_empty_repo
    self.errors.add(:base, 'An empty repository cannot be made public') if repository.empty?
  end

  def repo_path_validate
    validate_repo_path(:path, path)
  end

  def repo_path_new_validate
    validate_repo_path(:path_new, path_new)
  end

  def validate_repo_path(attribute, value)
    return if value.blank?

    errors.add(attribute, Gitskiff::PathRegex.repo_path_format_message) unless skip_path_format || Gitskiff::Regex.repo_path_regex.match?(value)

    normalized = value.downcase
    if Gitskiff::PathRegex::ILLEGAL_REPO_PATH_WORDS.any? { |reserved| reserved.casecmp?(value) }
      errors.add(attribute, ("'%{path}' is a reserved name and cannot be used" % { path: value }))
    end

    Gitskiff::PathRegex::ILLEGAL_REPO_PATH_SUFFIXES.each do |suffix|
      errors.add(attribute, ("Repository path cannot end with '%{suffix}'" % { suffix: })) if normalized.end_with?(suffix)
    end
  end

  def ban_change_private?
    current_user = Gitskiff::SafeRequestStore.store[:current_user]
    return false if current_user&.super_admin?

    page.present? && page.status.present?
  end

  def fetch_push_config
    return root.fetch_push_config if root.present?
    push_config || create_push_config
  end

  def fetch_push_config_without_create
    root.present? ? root.fetch_push_config_without_create : push_config
  end

  def invalidate_route_constraint_cache
    ns_id = namespace_id_before_last_save || namespace_id
    old_path = (path_before_last_save || path).downcase
    new_path = path.downcase

    [ old_path, new_path ].uniq.each do |p|
      key = "#{ns_id}:#{p}"
      Gitskiff::RepoRouteConstraint::PROCESS_CACHE.delete(key)
      Gitskiff::RepoRouteConstraint::NEGATIVE_CACHE.delete(key)
    end
  end

  def create_owner_membership
    return if creator_id.blank?

    repo_members.create!(user_id: creator_id, access_level: RepoMember::OWNER)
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
      Repos::Transfer::TransferService.new.handle_repo_relations(self, team_id_was)
    end

    if path_with_namespace_changed?
      Repos::Transfer::TransferService.new.handle_repo_wiki_relations(self)
    end

    repo_record_path_history
    repo_delete_cache

    if forbid_force_push_changed?
      entries = { 'receive.denyNonFastForwards' => forbid_force_push }
      repository.set_config(entries)
    end

    repo_delete_raw_cache_file if visibility_changed? && !visibility_public?
  end

  def on_repo_after_destroy
    dependent_destroy_issues_observer
    repo_update_forks_count

    Gitskiff::SafeRequestStore.store[:request_source] = :auto_trigger
    PullRequest.where(source_repo: id, state: 'opened').each do |pr|
      pr.updated_by_id = operator.id if operator.present?
      pr.close
    end
    repository.remove
    repo_delete_raw_cache_file
    repo_delete_cache

    Events::Factory.destroy_repo(self, operator.id) if operator.present?
    Rails.logger.info("Repo \"#{name_with_namespace}\" was removed")
    NotifyDelivery.where(channel: 'database', repo_id: id).delete_all
    ResourcePathHistories::RepoPathHistory.disable_repo(id, namespace&.path, path, true) rescue Gitskiff::AppLogger.warn 'Recording repo path history unsuccessful when deleting repo.'
  end

  def on_repo_commit
    prev_changes = previous_changes
    if transaction_include_any_action?([ :update ])
      if prev_changes.has_key?(:namespace_id)
        send_move_instructions
        after_namespace_id = prev_changes[:namespace_id][1] rescue nil
      end

      if (prev_changes.keys & %w[visibility team_id]).present? && namespace.present?
        namespace.expire_repo_ids_cache if namespace.respond_to?(:expire_repo_ids_cache)
        team.expire_repo_ids_cache if team_scoped? && team.respond_to?(:expire_repo_ids_cache)
      end

      repo_record_path_history
    elsif transaction_include_any_action?([ :destroy ])
      leave_pool_repository

      Git::ApiJob.perform_later('delete_events_by_repo', id, Time.current.to_s)
      namespace.expire_repo_ids_cache if namespace.present? && namespace.respond_to?(:expire_repo_ids_cache)
      team.expire_repo_ids_cache if team_scoped? && team.respond_to?(:expire_repo_ids_cache)
    elsif transaction_include_any_action?([ :create ])
      repo_create_statistics
      namespace.expire_repo_ids_cache if namespace.present? && namespace.respond_to?(:expire_repo_ids_cache)
      team.expire_repo_ids_cache if team_scoped? && team.respond_to?(:expire_repo_ids_cache)
    end
  end

  def on_repo_after_clear
    repository.expire_cache
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_default_branch_cache
    repository.expire_size_cache
    repository.expire_exists_cache
    expire_fragment "#{parent_id}_forked_count" if fork?

    Events::Factory.clear_repo(self, operator.id)
  end

  def repo_delete_cache
    usernames = team&.users&.pluck(:username) || []
    return if usernames.empty?
    keys = I18n.available_locales.flat_map do |l|
      usernames.flat_map do |username|
        [
          "views/user-community-sidebar-#{username}-#{l}",
          "views/user-community-sidebar-#{username}-#{l}-public"
        ]
      end
    end
    Rails.cache.delete_multi(keys)
  end

  def repo_delete_raw_cache_file
    raw_path = "#{Gitskiff.config.gitskiff.raw_cache_path}/#{path_with_namespace}"
    FileUtils.rm_rf(raw_path) if Dir.exist?(raw_path)
  end

  def dependent_destroy_issues_observer
    if destroyed_without == :issue && team_scoped?
      Repos::Transfer::TransferService.new.grafting_issues_tree(self)
      issues.update_all(repo_id: 0)
    else
      issues.destroy_all
    end
  end

  def repo_create_statistics
    ActiveRecord::Base.transaction do
      repo_update_forks_count

      if parent.present?
        Events::Factory.fork_repo(self, creator_id)
        RepoStatistic.fork_statistics_add(root_repo.team_id, root_id)
        Rails.logger.info("#{owner&.name} forked repo \"#{parent.name_with_namespace}\"")
        return
      end
      Events::Factory.create_repo(self, creator_id)

      repo_delete_cache

      Rails.logger.info("#{owner.name} created a new repo \"#{name_with_namespace}\"")
    end
  end

  def init_readme_content(getlocal, use_desc = true)
    getlocal ||= 'en'
    readme_template_path = "README.#{getlocal}.md"
    content_text = File.read(File.join(Rails.root.to_s + '/templates', readme_template_path))
    content_text.sub!('REPO_NAME', name)
    content_text.sub!(/\{([一-龥]|.|\n|\r)*?\}/, description) if description.present? && use_desc
    content_text
  end

  def save_readme
    # readme caching removed — no longer needed for private deployment
  end
end
