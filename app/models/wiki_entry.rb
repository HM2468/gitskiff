# frozen_string_literal: true

# WikiEntry — a node in the team-level document navigation tree. A node here
# represents "a position in the team's docs," never a file/directory on disk —
# that's WikiNode's job, scoped inside a single WikiSpace. Replaces DocNode.
# Polymorphic via entry_type/target_id (was file_type/file_id).
#
# entry_type values:
#   'Document'   — leaf pointing to a PostgreSQL-backed KbDocument
#   'Folder'     — a purely organizational grouping node with no backing file
#                  or directory (replaces DocDirectory); do not confuse with
#                  WikiNode's node_type: 'directory', which is a real git tree.
#   'AttachFile' — attachment
# == Schema Information
#
# Table name: wiki_entries
#
#  id                                                                  :bigint(8)        not null, primary key
#  deleted_at                                                          :datetime
#  deleted_path                                                        :text
#  entry_type(polymorphic type: 'Document' | 'Folder' | 'AttachFile') :string           not null
#  is_top                                                              :boolean          default(FALSE)
#  name                                                                :string           not null
#  password                                                            :string
#  public                                                              :integer          default(0)
#  sort                                                                :integer          default(0)
#  status                                                              :integer          default(0)
#  created_at                                                          :datetime         not null
#  updated_at                                                          :datetime         not null
#  creator_id                                                          :integer          default(0)
#  parent_id                                                           :integer          default(0), not null
#  repo_id                                                             :integer          default(0)
#  target_id(polymorphic FK to entry_type record)                      :integer          default(0), not null
#  team_id                                                             :integer          default(0), not null
#
# Indexes
#
#  idx_wiki_entry_entry_type_tid       (entry_type,target_id)
#  idx_wiki_entry_team_entry_type_tid  (team_id,entry_type,target_id)
#
class WikiEntry < ActiveRecord::Base
  # constants

  NO_AUTH_AND_NO_AUTH   = 11
  READ_AND_NO_AUTH      = 21
  READ_AND_READ         = 22
  WRITE_AND_NO_AUTH     = 31
  WRITE_AND_READ        = 32

  AUTH_ASSOCIATIONS = [ NO_AUTH_AND_NO_AUTH, READ_AND_NO_AUTH, READ_AND_READ,
                       WRITE_AND_NO_AUTH, WRITE_AND_READ ].freeze
  READ_AUTHS  = (AUTH_ASSOCIATIONS - [ NO_AUTH_AND_NO_AUTH ]).freeze
  WRITE_AUTHS = [ WRITE_AND_NO_AUTH, WRITE_AND_READ ].freeze

  PRIVATE      = 11
  INTERNAL     = 21
  PUBLIC_READ  = 22
  PUBLIC_WRITE = 32

  PUBLIC_AUTHS = [ PUBLIC_READ, PUBLIC_WRITE, WRITE_AND_READ ].freeze
  PUBLIC_NAMES = {
    NO_AUTH_AND_NO_AUTH => 'Private',
    READ_AND_NO_AUTH    => 'Read-only for all members',
    WRITE_AND_NO_AUTH   => 'Read and write for all members',
    READ_AND_READ       => 'Visible to visitors',
    WRITE_AND_READ      => 'Visible to visitors'
  }.freeze

  DES_KEY = '$$key_for_doc_preview$$'

  # Joins the folder names in deleted_path (a plain "/" would be ambiguous
  # in a name that contains one)
  PATH_SEPARATOR = ' / '

  # associations

  attr_accessor :operate_source

  belongs_to :target, polymorphic: true,
             foreign_key: :target_id, foreign_type: :entry_type
  belongs_to :team
  belongs_to :creator, class_name: 'User', foreign_key: :creator_id
  belongs_to :parent,  class_name: 'WikiEntry', foreign_key: :parent_id, optional: true

  has_many :wiki_entry_permissions, foreign_key: :entry_id, dependent: :destroy
  has_many :wiki_entry_ticket_refs, foreign_key: :entry_id, dependent: :destroy

  # Doc discussion panel: comments, attachments and the activity log
  has_many :comments,     as: :target,     dependent: :destroy
  has_many :attach_files, as: :attachable, dependent: :destroy
  has_many :operate_logs, as: :target,     dependent: :delete_all, inverse_of: :target

  # scopes

  scope :folders,        -> { where(entry_type: 'Folder') }
  scope :documents,      -> { where(entry_type: 'Document') }
  scope :attach_files,   -> { where(entry_type: 'AttachFile') }
  scope :without_deleted, -> { where(deleted_at: nil) }
  scope :only_deleted,    -> { where.not(deleted_at: nil) }

  # validations

  # Recycled rows keep their name but hold no place in the tree: a live entry
  # may take it, and a restore that clashes gets a suffix instead.
  validates_uniqueness_of :name,
    scope: [ :parent_id, :team_id, :entry_type ],
    message: 'A file named "%{value}" already exists in this directory',
    conditions: -> { where(deleted_at: nil) },
    if: :name_changed?

  # callbacks

  after_create :inherit_parent_permissions
  after_update :sync_document_title, if: -> { document? && saved_change_to_name? }

  def self.polymorphic_class_for(name)
    name == 'Document' ? KbDocument : super
  end


  # type helpers

  def folder?      = entry_type == 'Folder'
  def document?   = entry_type == 'Document'
  def attach_file? = entry_type == 'AttachFile'
  def deleted?     = deleted_at.present?
  def title        = name

  # password helpers

  def need_password?         = password.present?
  def password_key(user)     = "wiki_entry_password_#{id}_#{user.id}"

  def password_validate?(raw)
    password == Digest::SHA1.hexdigest(raw)
  end

  # recycle helpers

  # "A / B / Name": the ancestor folders' names, recycled ones included (the
  # rows still exist), then this entry's own. Recorded on deletion so a
  # restore can rebuild the location after the ancestors are gone.
  def recycle_path
    names = [ name ]
    cursor = parent_id
    while cursor != 0
      parent = WikiEntry.find_by(id: cursor)
      break if parent.blank?

      names.unshift(parent.name)
      cursor = parent.parent_id
    end
    names.join(PATH_SEPARATOR)
  end

  # The ancestor folder names of deleted_path, root first.
  def deleted_path_ancestors = deleted_path.to_s.split(PATH_SEPARATOR)[0...-1]

  # `path` is the path to record; a cascade passes the one it built while
  # walking the tree so every recycled row shares the same `at`.
  def move_to_recycle(at: Time.current, path: recycle_path)
    update!(deleted_at: at, deleted_path: path)
  end

  # access control

  def public_name = PUBLIC_NAMES[self.public] || 'Private'
  def public_auth? = PUBLIC_AUTHS.include?(self.public)

  # can_read? / can_write?. The team's global wiki bits open every entry of
  # the team, like TeamPolicy::Scope#resolve_wiki_entries does for the lists.
  [ 'read', 'write' ].each do |method|
    define_method "can_#{method}?" do |user|
      if method == 'read'
        return true if [ PUBLIC_READ, PUBLIC_WRITE ].include?(self.public)
        return true if team.present? && TeamPolicy.new(user, team).global_read_wiki?
      else
        return true if team.present? && TeamPolicy.new(user, team).global_update_wiki?
      end
      return false if user.blank?
      return true  if creator_id == user.id

      allowed = method == 'read' ? %w[read write] : %w[write]
      allowed.include?(get_permission_for(user).access_level)
    end
  end

  def get_permission_for(user)
    perm = wiki_entry_permissions.user_permissions(user).first
    return perm if perm.present?

    repo_perm = wiki_entry_permissions.repo_permissions(user).first
    return repo_perm if repo_perm.present?

    access_level = 'none'
    access_level = 'read' if READ_AUTHS.include?(self.public)
    if WRITE_AUTHS.include?(self.public) && team.present? && user.in_the_team?(team)
      access_level = 'write'
    end
    wiki_entry_permissions.new(access_level:)
  end

  def related_access_to(subject, access_level = 'read')
    return if subject.blank?
    perm = wiki_entry_permissions
             .where(target_type: subject.class.name, target_id: subject.id)
             .first
    if perm.blank?
      wiki_entry_permissions.create(
        target_type: subject.class.name, target_id: subject.id,
        access_level:, team_id:
      )
    elsif perm.access_level != access_level
      perm.update!(access_level:)
    end
  end

  def has_read_auth?(user)
    entry = self
    loop do
      return false unless entry.can_read?(user)
      entry = entry.parent
      return true if entry.blank? || !entry.folder?
    end
  end

  def favour_by?(user)
    return false unless user
    @favour_entry_ids ||= user.file_collections.pluck(:node_id)
    @favour_entry_ids.include?(id)
  end

  def parent_path
    return '' if parent_id.zero?
    path = []
    current_parent_id = parent_id
    loop do
      break if current_parent_id.zero?
      entry = WikiEntry.find_by(id: current_parent_id)
      break if entry.blank?
      path << entry.name
      current_parent_id = entry.parent_id
    end
    path.reverse.join('/')
  end

  private

  def sync_document_title
    # Read afresh so an earlier content update in the transaction cannot leave
    # a cached association holding an obsolete optimistic-lock version.
    team.kb_documents.find(target_id).update!(title: name)
  end

  def inherit_parent_permissions
    return if parent_id.zero?
    team.wiki_entry_permissions.where(entry_id: parent_id).each do |perm|
      param = { target_type: perm.target_type, target_id: perm.target_id }
      next if wiki_entry_permissions.where(param).exists?
      wiki_entry_permissions.create(param.merge(access_level: perm.access_level, team_id:))
    end
  end
end
