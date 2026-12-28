# frozen_string_literal: true

# == Schema Information
#
# Table name: repo_path_histories
#
#  id           :integer          not null, primary key
#  applied_time :datetime         not null
#  used_path    :string           default(""), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  namespace_id :integer          default(0), not null
#  repo_id      :integer          default(0), not null
#
# Indexes
#
#  idx_rph_on_repo_id                    (repo_id)
#  uq_rph_on_namespace_id_and_used_path  (namespace_id, lower((used_path)::text)) UNIQUE
#

# One row per repository path rename: the path the repository just left, in
# the namespace it is in — keyed by the namespace's id, never by a namespace
# path, so a namespace rename does not reach this table. Repo.find_with_namespace
# goes through it once the namespace is resolved. A transfer deletes the
# repository's rows (the old address went with the permissions) and a destroy
# deletes them with the repository (dependent: :delete_all); an address that
# still belongs to a repository is refused before the save
# (Repo.exists_same_path_with_namespace?). See docs/design/path_history.md.
class RepoPathHistory < ActiveRecord::Base
  belongs_to :repo

  # The repository that had `path` in the namespace with id `namespace_id`
  # and still lives there; nil when no alias holds the path
  def self.repo_for(namespace_id, path)
    return if path.blank?

    repo_id = where(namespace_id:).where('lower(used_path) = ?', path.downcase).pick(:repo_id)
    Repo.find_by(id: repo_id, namespace_id:) if repo_id
  end

  # Whether `path` is a former address of a repository other than the one
  # with id `except_repo_id` (nil: of any repository) in the namespace
  def self.taken?(namespace_id, path, except_repo_id: nil)
    return false if path.blank?

    scope = where(namespace_id:).where('lower(used_path) = ?', path.downcase)
    scope = scope.where.not(repo_id: except_repo_id) if except_repo_id
    scope.exists?
  end

  # Records the rename of a repository from `from` to `to`: `from` becomes an
  # alias; a former alias equal to `to` is dropped, it is the current path again
  def self.record_rename(repo, from, to)
    where(repo_id: repo.id).where('lower(used_path) = ?', to.downcase).delete_all if to.present?
    return if from.blank? || from.downcase == to&.downcase

    create!(repo_id: repo.id, namespace_id: repo.namespace_id, used_path: from, applied_time: Time.current)
  end
end
