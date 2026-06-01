# frozen_string_literal: true

# WikiEntry — tree node in the wiki/KB document hierarchy.
# Replaces DocNode. Polymorphic via entry_type/target_id (was file_type/file_id).
#
# entry_type values:
#   'WikiSpace'  — leaf pointing to a WikiSpace (repo wiki or team KB space)
#   'Folder'     — virtual folder (no backing file, replaces DocDirectory)
#   'AttachFile' — attachment
# == Schema Information
#
# Table name: wiki_entries
#
#  id                                                                  :bigint(8)        not null, primary key
#  deleted_at                                                          :datetime
#  entry_type(polymorphic type: 'WikiSpace' | 'Folder' | 'AttachFile') :string(191)      not null
#  is_top                                                              :boolean          default(FALSE)
#  name                                                                :string(191)      not null
#  password                                                            :string(191)
#  public                                                              :integer          default(0)
#  sort                                                                :integer          default(0)
#  status                                                              :integer          default(0)
#  created_at                                                          :datetime         not null
#  updated_at                                                          :datetime         not null
#  creator_id                                                          :integer          default(0)
#  parent_id                                                           :integer          default(0), not null
#  repo_id                                                             :integer          default(0)
#  scrum_sprint_id                                                     :integer          default(0), not null
#  target_id(polymorphic FK to entry_type record)                      :integer          default(0), not null
#  team_id                                                             :integer          default(0), not null
#
# Indexes
#
#  index_wiki_entries_on_entry_type_and_target_id              (entry_type,target_id)
#  index_wiki_entries_on_team_id_and_entry_type_and_target_id  (team_id,entry_type,target_id)
#  index_wiki_entries_on_team_id_and_scrum_sprint_id           (team_id,scrum_sprint_id)
#
class WikiEntry < ActiveRecord::Base
  # ── constants (mirrors DocNode) ───────────────────────────────────────────────

  NO_AUTH_AND_NO_AUTH   = 11
  READ_AND_NO_AUTH      = 21
  READ_AND_READ         = 22
  WRITE_AND_NO_AUTH     = 31
  WRITE_AND_READ        = 32

  AUTH_ASSOCIATIONS = [NO_AUTH_AND_NO_AUTH, READ_AND_NO_AUTH, READ_AND_READ,
                       WRITE_AND_NO_AUTH, WRITE_AND_READ].freeze
  READ_AUTHS  = (AUTH_ASSOCIATIONS - [NO_AUTH_AND_NO_AUTH]).freeze
  WRITE_AUTHS = [WRITE_AND_NO_AUTH, WRITE_AND_READ].freeze

  PRIVATE      = 11
  INTERNAL     = 21
  PUBLIC_READ  = 22
  PUBLIC_WRITE = 32

  PUBLIC_AUTHS = [PUBLIC_READ, PUBLIC_WRITE, WRITE_AND_READ].freeze
  PUBLIC_NAMES = {
    NO_AUTH_AND_NO_AUTH => 'Private',
    READ_AND_NO_AUTH    => 'Read-only for all members',
    WRITE_AND_NO_AUTH   => 'Read and write for all members',
    READ_AND_READ       => 'Visible to visitors',
    WRITE_AND_READ      => 'Visible to visitors'
  }.freeze

  DES_KEY = '$$key_for_doc_preview$$'

  # ── associations ──────────────────────────────────────────────────────────────

  attr_accessor :operate_source

  belongs_to :target, polymorphic: true,
             foreign_key: :target_id, foreign_type: :entry_type
  belongs_to :team
  belongs_to :creator, class_name: 'User', foreign_key: :creator_id
  belongs_to :parent,  class_name: 'WikiEntry', foreign_key: :parent_id, optional: true

  has_many :wiki_entry_permissions, foreign_key: :entry_id, dependent: :destroy
  has_many :wiki_entry_ticket_refs, foreign_key: :entry_id, dependent: :destroy

  # ── scopes ────────────────────────────────────────────────────────────────────

  scope :folders,        -> { where(entry_type: 'Folder') }
  scope :spaces,         -> { where(entry_type: 'WikiSpace') }
  scope :attach_files,   -> { where(entry_type: 'AttachFile') }
  scope :without_deleted, -> { where(deleted_at: nil) }
  scope :only_deleted,    -> { where.not(deleted_at: nil) }

  # ── validations ───────────────────────────────────────────────────────────────

  validates_uniqueness_of :name,
    scope: [:parent_id, :team_id, :entry_type],
    message: 'A file named "%{value}" already exists in this directory',
    if: :name_changed?

  # ── callbacks ─────────────────────────────────────────────────────────────────

  after_create  :inherit_parent_permissions
  after_destroy :clear_ticket_recycle_bin_link

  # ── type helpers ──────────────────────────────────────────────────────────────

  def folder?      = entry_type == 'Folder'
  def wiki_space?  = entry_type == 'WikiSpace'
  def attach_file? = entry_type == 'AttachFile'
  def deleted?     = deleted_at.present?
  def title        = name

  # ── password helpers ──────────────────────────────────────────────────────────

  def need_password?         = password.present?
  def password_key(user)     = "wiki_entry_password_#{id}_#{user.id}"

  def password_validate?(raw)
    password == Digest::SHA1.hexdigest(raw)
  end

  # ── recycle helpers ───────────────────────────────────────────────────────────

  def move_to_recycle
    update(updated_at: Time.now, deleted_at: Time.now)
  end

  # ── access control ────────────────────────────────────────────────────────────

  def public_name = PUBLIC_NAMES[self.public] || 'Private'
  def public_auth? = PUBLIC_AUTHS.include?(self.public)

  # can_read? / can_write?
  ['read', 'write'].each do |method|
    define_method "can_#{method}?" do |user|
      if method == 'read'
        return true if [PUBLIC_READ, PUBLIC_WRITE].include?(self.public)
        return true if team.present? && TeamPolicy.new(user, team).global_read_doc?
      else
        return true if team.present? && TeamPolicy.new(user, team).global_update_doc?
      end
      return false if user.blank?
      return true  if creator_id == user.id

      required = method == 'read' ? WikiEntryPermission::AUTH_READ : WikiEntryPermission::AUTH_WRITE
      get_permission_for(user).access_level >= required
    end
  end

  def get_permission_for(user)
    perm = wiki_entry_permissions.user_permissions(user).first
    return perm if perm.present?

    repo_perm = wiki_entry_permissions.repo_permissions(user).first
    return repo_perm if repo_perm.present?

    access_level = WikiEntryPermission::NO_AUTH
    access_level = WikiEntryPermission::AUTH_READ if READ_AUTHS.include?(self.public)
    if WRITE_AUTHS.include?(self.public) && team.present? && user.in_the_team?(team)
      access_level = WikiEntryPermission::AUTH_WRITE
    end
    wiki_entry_permissions.new(access_level:)
  end

  def related_access_to(subject, access_level = WikiEntryPermission::AUTH_READ)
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

  # ── class methods ─────────────────────────────────────────────────────────────

  def self.generate_path(doc_name, team)
    doc_path = Gitskiff::TranslationService.translate(doc_name)
    if doc_path.blank?
      doc_path = SecureRandom.uuid
    elsif team.wiki_spaces.find_by(path: doc_path).present?
      doc_path += "_#{Time.now.to_i}"
    end
    doc_path
  end

  private

  def inherit_parent_permissions
    return if parent_id.zero?
    team.wiki_entry_permissions.where(entry_id: parent_id).each do |perm|
      param = { target_type: perm.target_type, target_id: perm.target_id }
      next if wiki_entry_permissions.where(param).exists?
      wiki_entry_permissions.create(param.merge(access_level: perm.access_level, team_id:))
    end
  end

  def clear_ticket_recycle_bin_link
    WikiEntryTicketRef.where(entry_id: id).each(&:destroy)
  end
end
