# frozen_string_literal: true

# == Schema Information
#
# Table name: namespace_path_histories
#
#  id           :integer          not null, primary key
#  namespace_id :integer          default(0), not null
#  used_path    :string           default(""), not null
#  applied_time :datetime         not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#
# Indexes
#
#  idx_nph_on_namespace_id  (namespace_id)
#  uq_nph_on_used_path      (lower((used_path)::text)) UNIQUE
#

# One row per namespace rename: the path a team's or a user's namespace just
# left, with the id it still answers to — Namespace.find_by_path goes through
# it for an address that is no namespace's current path. The map grows by a
# rename and shrinks when the namespace is destroyed or takes a former path
# back; nothing is disabled to hand an address over — an address that still
# belongs to a namespace is refused before the save (Namespace.path_taken?).
# See docs/design/path_history.md.
class NsPathHistory < ActiveRecord::Base
  self.table_name = 'namespace_path_histories'

  belongs_to :namespace

  # The namespace that had `path` before a rename; nil when no alias holds it
  def self.namespace_id_by_path(path)
    return if path.blank?

    where('lower(used_path) = ?', path.downcase).pick(:namespace_id)
  end

  # Whether `path` is a former address of a namespace other than the one with
  # id `namespace_id` (nil: of any namespace)
  def self.taken?(path, namespace_id: nil)
    return false if path.blank?

    scope = where('lower(used_path) = ?', path.downcase)
    scope = scope.where.not(namespace_id:) if namespace_id
    scope.exists?
  end

  # Records the rename of a namespace from `from` to `to`: `from` becomes an
  # alias; a former alias equal to `to` is dropped, it is the current path again
  def self.record_rename(namespace, from, to)
    where(namespace_id: namespace.id).where('lower(used_path) = ?', to.downcase).delete_all if to.present?
    return if from.blank? || from.downcase == to&.downcase

    create!(namespace_id: namespace.id, used_path: from, applied_time: Time.current)
  end
end
