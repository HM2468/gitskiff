module Routable
  GroupLevelTooDeepError = Class.new(StandardError)

  extend ActiveSupport::Concern
  included do
    before_validation :prepare_route
    before_save :prepare_route # in case validation is skipped
    after_update :rename_descendants
    after_validation :set_path_errors
    after_validation :set_name_errors

    validates_presence_of :parent_id
    validates :complete_path,
              length:     { within: 1..512 },
              presence:   true,
              uniqueness: { case_sensitive: false }
    validates :complete_name, presence: true, length: { maximum: 512 }
    validates :complete_name, format: { with: Gitskiff::Regex.namespace_complete_name_regex, message: :forbidden }, if: :name_changed?

    scope :inside_path, ->(path) { where('"namespaces".complete_path LIKE ?', "#{sanitize_sql_like(path)}/%") }
    scope :list_search, ->(query) { where('namespaces.name LIKE :query', query: "%#{query.strip}%") }
  end

  def parent_ids_set
    Rails.cache.fetch("namespace_parents_#{complete_path}_2") do
      res   = []
      p     = self.parent
      index = 1
      res << [ index, self.parent_id ]
      search_time = 0
      while p.parent_id != 0
        search_time += 1
        raise GroupLevelTooDeepError if search_time > ::Namespace.number_of_ancestors_allowed
        index += 1
        res << [ index, p.parent_id ]
        p = p.parent
      end
      res
    end
  end

  def parent_ids
    parent_ids_set.sort { |a, b| a.first <=> b.first }.map(&:last)
  end

  def parents
    res               = []
    reload_parent_ids = proc { |_| parent_ids }
    Retryable.retryable(exception_cb: reload_parent_ids, on: [ ::ActiveRecord::RecordNotFound ]) do
      res = Namespace.find(parent_ids).sort { |a, b| a.id <=> b.id }
    end
    res
  end

  def names
    parent_paths = parents.map(&:display_name)
    parent_paths << self.display_name
  end

  def build_complete_path
    return path unless parent.present?
    "#{parent.complete_path}/#{path}"
  end

  def build_complete_name
    return name unless parent.present?
    "#{parent.complete_name}/#{name}"
  end

  private

  def set_path_errors
    path_errors = self.errors.delete(:"complete_path")
    return unless self.errors[:path].empty?

    path_errors&.each do |msg|
      self.errors.add(:path, msg)
    end
  end

  def set_name_errors
    path_errors = self.errors.delete(:"complete_name")
    return unless self.errors[:name].empty?

    path_errors&.each do |msg|
      self.errors.add(:name, msg)
    end
  end

  def prepare_route
    return unless path_changed? || name_changed? || parent_id_changed?
    self.complete_name = build_complete_name
    self.complete_path = build_complete_path
  end

  def rename_descendants
    return unless saved_change_to_complete_path? || saved_change_to_complete_name? || saved_change_to_parent_id?

    old_complete_path = saved_change_to_complete_path&.first || complete_path
    old_complete_name = saved_change_to_complete_name&.first

    return unless old_complete_path.present?

    Namespace.inside_path(old_complete_path).each do |child|
      attributes = {}

      if old_complete_path && child.path.present?
        attributes[:complete_path] = child.complete_path.sub(old_complete_path, complete_path)
      end

      if old_complete_name && child.name.present?
        attributes[:complete_name] = child.complete_name.sub(old_complete_name, complete_name)
      end

      if attributes.present?
        # Callbacks must be run manually
        child.update_columns(attributes.merge(updated_at: Time.current))
      end
    end
  end
end
