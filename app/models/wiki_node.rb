# frozen_string_literal: true

# WikiNode — a file or directory node within a WikiSpace.
# Replaces WikiSort. Content is never cached in DB; read from Gitaly via git_path.
# == Schema Information
#
# Table name: wiki_nodes
#
#  id                                                                         :bigint(8)        not null, primary key
#  extname                                                                    :string(191)      default("")
#  git_path(Full path inside wiki repo e.g. 'Home' or 'docs/api-guide/Intro') :string(1024)     default(""), not null
#  last_updated_at                                                            :datetime
#  mentioned_user_ids(PG integer array (was varchar CSV in wiki_sorts))       :integer          default([]), not null, is an Array
#  name                                                                       :string(1024)     not null
#  node_type                                                                  :string           default("unknown"), not null
#  sort_order(display order)                                                  :integer          default(0)
#  status                                                                     :integer          default("public")
#  created_at                                                                 :datetime         not null
#  updated_at                                                                 :datetime         not null
#  creator_id                                                                 :integer          default(0)
#  editing_user_id                                                            :integer          default(0)
#  editor_id                                                                  :integer          default(0)
#  parent_id                                                                  :integer          default(0), not null
#  space_id(FK -> wiki_spaces)                                                :integer          not null
#  team_id                                                                    :integer          default(0), not null
#
# Indexes
#
#  index_wiki_nodes_on_git_path                (git_path)
#  index_wiki_nodes_on_mentioned_user_ids      (mentioned_user_ids) USING gin
#  index_wiki_nodes_on_space_id                (space_id)
#  index_wiki_nodes_on_space_id_and_parent_id  (space_id,parent_id)
#
class WikiNode < ActiveRecord::Base
  enum :node_type, { unknown: 'unknown', file: 'file', directory: 'directory' }, prefix: :node
  enum :status, { public: 0, read_restricted: 10, write_restricted: 30, admin_restricted: 40 }, prefix: :access

  # Disable STI — node_type is a string enum, not a class discriminator.
  self.inheritance_column = nil

  belongs_to :wiki_space,   foreign_key: :space_id
  belongs_to :team
  belongs_to :creator,      class_name: 'User', foreign_key: :creator_id,      optional: true
  belongs_to :editor,       class_name: 'User', foreign_key: :editor_id,       optional: true
  belongs_to :editing_user, class_name: 'User', foreign_key: :editing_user_id, optional: true

  after_save   :touch_space_timestamp
  after_commit :trigger_mention_notification, on: [ :create, :update ]

  def file?      = node_file?
  def directory? = node_directory?
  def filename   = extname.present? ? "#{name}#{extname}" : "#{name}.md"
  def title      = name

  # Read content from Gitaly — no DB cache.
  def content(version: nil)
    page = wiki_space.wiki.get_wiki_page(
      git_path,
      sha:  version || Gitskiff::Wiki::BRANCH,
      type: file? ? :blob : :tree
    )
    page&.content
  end

  def parent_path
    parts = git_path.to_s.split('/')
    parts.length > 1 ? parts[0..-2].join('/') : ''
  end

  # Build or find the node chain for a slash-separated path within a space.
  def self.create_by_path(path, space_id)
    parts     = path.to_s.split('/')
    space     = WikiSpace.find(space_id)
    parent_id = 0
    node      = nil

    parts.each_with_index do |seg, idx|
      next if seg.blank?

      is_last   = idx == parts.length - 1
      node_type = is_last ? 'file' : 'directory'
      prefix    = space.root_git_path.present? ? "#{space.root_git_path}/" : ''
      git_path  = "#{prefix}#{parts[0..idx].join('/')}"

      node = space.wiki_nodes.find_by(name: seg, parent_id:) ||
             space.wiki_nodes.create!(
               name: seg, parent_id:, node_type:, git_path:, team_id: space.team_id
             )
      parent_id = node.id
    end

    node
  end

  private

  def touch_space_timestamp
    wiki_space&.update_column(:last_updated_at, Time.now)
  end

  def trigger_mention_notification
    return unless previous_changes.key?(:mentioned_user_ids)

    before_ids = Array(previous_changes[:mentioned_user_ids].first).map(&:to_i)
    after_ids  = Array(previous_changes[:mentioned_user_ids].last).map(&:to_i)
    new_ids    = after_ids - before_ids
    return if new_ids.blank?

    EventBus.publish(
      'wiki.document_mentioned',
      actor:    User.find_by(id: editor_id),
      subject:  self,
      team:     wiki_space&.team,
      metadata: { recipient_ids: new_ids }
    )
  end
end
