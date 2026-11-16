# frozen_string_literal: true

# WikiNode — an index of a file or directory inside a WikiSpace's git repo.
# Content is never cached in DB; read from Gitaly via git_path.
# == Schema Information
#
# Table name: wiki_nodes
#
#  id                                                                         :bigint(8)        not null, primary key
#  extname                                                                    :string           default("")
#  git_path(Full path inside wiki repo e.g. 'Home' or 'docs/api-guide/Intro') :string(1024)     default(""), not null
#  last_updated_at                                                            :datetime
#  name                                                                       :string(1024)     not null
#  node_type                                                                  :string           default("unknown"), not null
#  sort_order(display order)                                                  :integer          default(0)
#  created_at                                                                 :datetime         not null
#  updated_at                                                                 :datetime         not null
#  creator_id                                                                 :integer          default(0)
#  editor_id                                                                  :integer          default(0)
#  parent_id                                                                  :integer          default(0), not null
#  space_id(FK -> wiki_spaces)                                                :integer          not null
#  team_id                                                                    :integer          default(0), not null
#
# Indexes
#
#  idx_wiki_nodes_git_path            (git_path)
#  idx_wiki_nodes_space_id            (space_id)
#  idx_wiki_nodes_space_id_parent     (space_id,parent_id)
#
class WikiNode < ActiveRecord::Base
  enum :node_type, { unknown: 'unknown', file: 'file', directory: 'directory' }, prefix: :node

  # Disable STI — node_type is a string enum, not a class discriminator.
  self.inheritance_column = nil

  belongs_to :wiki_space,   foreign_key: :space_id
  belongs_to :team
  # creator_id/editor_id are a cached copy of what git log already records
  # (commit author) — kept here to avoid a Gitaly round trip on every read.
  # Gitaly/git history is the source of truth if the two ever disagree.
  belongs_to :creator,      class_name: 'User', foreign_key: :creator_id,      optional: true
  belongs_to :editor,       class_name: 'User', foreign_key: :editor_id,       optional: true

  after_save :touch_space_timestamp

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

  # The only sanctioned way to persist where this node lives in the repo.
  # wiki_page (a Gitskiff::WikiPage) already knows its own path/title/extname —
  # callers must not reconstruct git_path by hand (that's how it drifts out of
  # sync with what Gitaly actually has on disk).
  def sync_path_from!(wiki_page)
    raise ArgumentError, 'sync_path_from! requires a wiki_page (Gitaly returned nil)' if wiki_page.nil?

    update!(
      git_path:  wiki_page.path,
      name:      wiki_page.title,
      extname:   wiki_page.extname.presence,
      node_type: wiki_page.type == :tree ? 'directory' : 'file'
    )
  end

  private

  def touch_space_timestamp
    wiki_space&.update_column(:last_updated_at, Time.current)
  end
end
