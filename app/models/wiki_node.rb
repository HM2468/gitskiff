# frozen_string_literal: true

# WikiNode — a file or directory node within a WikiSpace.
# Replaces WikiSort. Content is never cached in DB; read from Gitaly via git_path.
class WikiNode < ActiveRecord::Base
  FILE_TYPE      = 1
  DIRECTORY_TYPE = 2
  UNKNOWN_TYPE   = 0

  # Disable STI — node_type is an integer enum, not a class discriminator.
  self.inheritance_column = nil

  belongs_to :wiki_space,   foreign_key: :space_id
  belongs_to :team
  belongs_to :creator,      class_name: 'User', foreign_key: :creator_id,      optional: true
  belongs_to :editor,       class_name: 'User', foreign_key: :editor_id,       optional: true
  belongs_to :editing_user, class_name: 'User', foreign_key: :editing_user_id, optional: true
  has_many   :wiki_node_versions, foreign_key: :node_id, dependent: :delete_all

  after_save   :touch_space_timestamp
  after_commit :trigger_mention_notification, on: [:create, :update]

  def file?      = node_type == FILE_TYPE
  def directory? = node_type == DIRECTORY_TYPE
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
      node_type = is_last ? FILE_TYPE : DIRECTORY_TYPE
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

    Notification::DispatchJob.perform_later(
      :doc,
      actor_id:      editor_id,
      wiki_node_id:  id,
      recipient_ids: new_ids
    )
  end
end
