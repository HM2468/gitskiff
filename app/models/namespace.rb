# encoding: utf-8

# == Schema Information
#
# Table name: namespaces(Namespaces)
#
#  id             :integer          not null, primary key
#  address        :string
#  complete_name  :string
#  complete_path  :string
#  initial_branch :string           default("master")
#  kind           :string           default("user"), not null
#  name           :string
#  path           :string
#  created_at     :datetime
#  updated_at     :datetime
#  entity_id      :bigint(8)
#  owner_id       :integer          not null
#  parent_id      :integer          default(0), not null
#
# Indexes
#
#  idx_namespaces_complete_path_ci         (lower((complete_path)::text)) UNIQUE
#  idx_namespaces_name                     (name)
#  idx_namespaces_parent                   (parent_id)
#  idx_namespaces_parent_updated           (parent_id,updated_at)
#  idx_namespaces_path                     (path)
#  index_namespaces_on_kind                (kind)
#  index_namespaces_on_kind_and_entity_id  (kind,entity_id) UNIQUE
#  uq_namespaces_complete_path             (complete_path) UNIQUE
#

class Namespace < ActiveRecord::Base
  include Routable

  enum :kind, { user: 'user', team: 'team' }, prefix: false

  MAX_ANCESTORS = Gitskiff::PathRegex::MAX_NAMESPACE_ANCESTORS

  def self.number_of_ancestors_allowed
    MAX_ANCESTORS
  end

  attr_accessor :skip_mailer, :skip_destroy_notification

  belongs_to :parent, class_name: 'Namespace'
  has_many :children, class_name: 'Namespace', foreign_key: :parent_id

  has_many :repos
  has_many :namespace_repos, foreign_key: 'namespace_id', class_name: 'Repo'
  has_many :path_histories, class_name: 'ResourcePathHistories::NamespacePathHistory'
  belongs_to :owner, class_name: 'User'
  belongs_to :user, foreign_key: :entity_id, primary_key: :id,
             class_name: 'User', optional: true
  belongs_to :team, foreign_key: :entity_id, primary_key: :id,
             class_name: 'Team', optional: true
  validates :owner, presence: true
  validates :name, presence: true, length: { maximum: 191 }
  validates :name, format: { with: Gitskiff::Regex::NAMESPACE_NAME, message: :forbidden }, if: :name_changed?
  validates :path, presence: true,
            exclusion: { in: Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS, message: :exclusion },
            format: { with: Gitskiff::Regex::NAMESPACE_PATH, message: :first_forbidden },
            if: -> { path_changed? }
  validate :validate_path_stricter, if: -> { path_changed? && errors[:path].empty? }
  validate :check_branch_name

  before_validation do
    self.name &&= self.name.strip
    self.entity_id ||= owner_id if user?
  end

  before_create :on_namespace_before_create
  # Rails 8.1 applies a save's changes before the after_update callbacks run,
  # so a changed path is read from the saved changes there, never with path_changed?
  after_update :handle_path_change, if: :saved_change_to_path?
  after_update :invalidate_route_constraint_cache, if: :saved_change_to_path?
  after_destroy :invalidate_route_constraint_cache
  after_create :on_namespace_after_create
  after_destroy :on_namespace_after_destroy
  after_commit :on_namespace_commit

  PATH_ERROR_CODE = {
    valid_path:   0,
    path_blank:   1,
    path_length:  2,
    path_format:  3,
    path_existed: 4
  }

  def self.find_by_path(path)
    namespace = find_by(complete_path: path)
    return namespace if namespace.present?

    reloaded_path = ResourcePathHistories::NamespacePathHistory.get_current_path_by_history(path)
    path = reloaded_path if reloaded_path.present?
    find_by(complete_path: path)
  end

  def self.path_taken?(path)
    where('lower(complete_path) = ?', path.downcase).exists?
  end

  def validate_path_stricter
    errors.add(:path, :second_forbidden) if new_record? && Gitskiff::Regex::FRONT_PATH !~ path
  end

  def to_param
    complete_path
  end

  def display_name
    (team? ? team&.name : user&.name) || name
  end

  def display_complete_name
    (team? ? team&.complete_name : nil) || complete_name || display_name
  end

  def self.validate_route_path(path, path_was = nil)
    return [ false, 'Address cannot be empty', PATH_ERROR_CODE[:path_blank] ] if path.blank?
    return [ false, 'Address only supports 2 to 35 characters', PATH_ERROR_CODE[:path_length] ] if (2..35).exclude?(path.length)
    return [ false, 'The address only allows letters, numbers, underscores (_), hyphens (-), at least 2 characters long, must start with a letter, and cannot end with a special character.', PATH_ERROR_CODE[:path_format] ] if Gitskiff::Regex::FRONT_PATH !~ path
    if Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS.include?(path.downcase) ||
       Namespace.path_taken?(path) ||
      Rails.cache.read("namespace_retains_#{path.downcase}") == '1'
      return [ false, 'Address already exists', PATH_ERROR_CODE[:path_existed] ]
    end
    if path_was.present? && Rails.cache.read("limit_namespace_frq_#{path_was.downcase}") == '1'
      return [ false, 'The team namespace can be modified again after two hours' ]

    end

    [ true, 'Address valid', PATH_ERROR_CODE[:valid_path] ]
  end


  def handle_path_change
    # path_was already holds the new path here (see the callback)
    previous_path = path_before_last_save
    Gitskiff::AppLogger.info "ChangeUsername:was - #{previous_path} - now - #{path}"
    begin
      notify_repo_owners_of_path_change unless skip_mailer
    rescue => e
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e} - #{previous_path} - now - #{path}"
      false
    ensure
      Rails.cache.write("namespace_retains_#{previous_path.downcase}", '1', expires_in: 10.minutes)
      Rails.cache.write("limit_namespace_frq_#{path.downcase}", '1', expires_in: 2.hours) if team?
    end
  end

  def notify_repo_owners_of_path_change
    receive_ids = namespace_repos.pluck(:creator_id).uniq
    receive_ids.each do |receive_id|
      EventBus.publish(
        'system.namespace_path_changed',
        actor:    nil,
        subject:  nil,
        metadata: { 'recipient_id' => receive_id, 'namespace_id' => self.id }
      )
    end
  end

  def web_url
    [ Gitskiff.config.gitskiff.url, to_param ].join('/')
  end

  def save_path_history(previous_path)
    begin
      ActiveRecord::Base.transaction do
        ResourcePathHistories::NamespacePathHistory.save_space_path(self, previous_path)
        ResourcePathHistories::RepoPathHistory.save_space_repos_paths(self, previous_path) unless self.repos.empty?
      end
    rescue => e
    end
  end

  private

  def invalidate_route_constraint_cache
    old_key = (path_before_last_save || path).downcase
    new_key = path.downcase
    [ old_key, new_key ].uniq.each do |key|
      Gitskiff::NamespaceRouteConstraint::PROCESS_CACHE.delete(key)
      Gitskiff::NamespaceRouteConstraint::NEGATIVE_CACHE.delete(key)
    end
  end

  def on_namespace_before_create
    self.initial_branch = 'main'
    return if address.present?

    self.address ||= Setting.get_random_new_namespace_route
  end

  def on_namespace_after_create
    if team?
      if Rails.cache.exist?('admin_teams_list_key')
        value = Rails.cache.read('admin_teams_list_key')
        Rails.cache.write('admin_teams_list_key', value.to_i + 1)
      end
    end
  end

  def on_namespace_after_destroy
    if team?
      if Rails.cache.exist?('admin_teams_list_key')
        value = Rails.cache.read('admin_teams_list_key')
        Rails.cache.write('admin_teams_list_key', value.to_i - 1)
      end
    end

    repos.destroy_all
  end

  def on_namespace_commit
    prev_changes = previous_changes
    if transaction_include_any_action?([ :destroy ])
      EventBus.publish(
        'system.team_destroyed',
        actor:    nil,
        subject:  nil,
        metadata: { 'owner_id' => owner_id, 'team_id' => id, 'team_name' => name }
      ) if team? && !skip_destroy_notification
    end

    record_path_history_async(prev_changes)
  end

  def record_path_history_async(prev_changes)
    record_option = commit_action
    Namespace::PathHistoryJob.perform_later(:record_path_history, id, prev_changes, path, record_option) unless record_option.blank?
  rescue => e
  end

  def commit_action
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

  def check_branch_name
    valid_branch = GitObject::RefValidator.validate(self.initial_branch)
    unless valid_branch
      errors.add(:name, 'Invalid Branch Name')
    end
  end
end
