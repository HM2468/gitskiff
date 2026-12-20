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
  has_many :path_histories, class_name: 'NsPathHistory', dependent: :delete_all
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
  after_update :record_path_rename, if: :saved_change_to_path?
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

  # The namespace at `path` — its current one, or a former one it still
  # answers to through NsPathHistory (docs/path_history.md). Case-insensitive,
  # like idx_namespaces_complete_path_ci and the route constraints.
  def self.find_by_path(path, kind: nil)
    return if path.blank?

    scope = kind ? where(kind:) : all
    scope.find_by('lower(complete_path) = ?', path.downcase) ||
      scope.find_by(id: NsPathHistory.namespace_id_by_path(path))
  end

  # Whether `path` is a namespace address: the current path of a namespace,
  # or a former one its owner still holds as an alias. The namespace with id
  # `namespace_id` is left out, so it may take one of its own former paths back.
  def self.path_taken?(path, namespace_id: nil)
    return false if path.blank?

    scope = where('lower(complete_path) = ?', path.downcase)
    scope = scope.where.not(id: namespace_id) if namespace_id
    scope.exists? || NsPathHistory.taken?(path, namespace_id:)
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

  def self.validate_route_path(path)
    return [ false, 'Address cannot be empty', PATH_ERROR_CODE[:path_blank] ] if path.blank?
    return [ false, 'Address only supports 2 to 35 characters', PATH_ERROR_CODE[:path_length] ] if (2..35).exclude?(path.length)
    return [ false, 'The address only allows letters, numbers, underscores (_), hyphens (-), at least 2 characters long, must start with a letter, and cannot end with a special character.', PATH_ERROR_CODE[:path_format] ] if Gitskiff::Regex::FRONT_PATH !~ path
    if Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS.include?(path.downcase) ||
       Namespace.path_taken?(path) ||
      Rails.cache.read("namespace_retains_#{path.downcase}") == '1'
      return [ false, 'Address already exists', PATH_ERROR_CODE[:path_existed] ]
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

  private

  # Inside the saving transaction (after_update), so the old address resolves
  # the moment the rename is committed and a failed write rolls the rename
  # back: one row for the path the namespace left, whatever it holds. The old
  # address of every repository follows from the namespace alone.
  def record_path_rename
    NsPathHistory.record_rename(self, path_before_last_save, path)
  end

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

    # The path is free once the namespace is gone; it is held briefly so a
    # new namespace cannot take it in the moment of the destroy
    Rails.cache.write("namespace_retains_#{path.downcase}", '1', expires_in: 10.minutes)

    repos.destroy_all
  end

  def on_namespace_commit
    if transaction_include_any_action?([ :destroy ])
      EventBus.publish(
        'system.team_destroyed',
        actor:    nil,
        subject:  nil,
        metadata: { 'owner_id' => owner_id, 'team_id' => id, 'team_name' => name }
      ) if team? && !skip_destroy_notification
    end
  end

  def check_branch_name
    valid_branch = GitObject::RefValidator.validate(self.initial_branch)
    unless valid_branch
      errors.add(:name, 'Invalid Branch Name')
    end
  end
end
