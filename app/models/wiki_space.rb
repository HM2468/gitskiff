# frozen_string_literal: true

# Repository wikis own a Git repository. Team documents use KbDocument.
class WikiSpace < ActiveRecord::Base
  attr_accessor :updated_by

  belongs_to :repo
  belongs_to :team, optional: true
  belongs_to :creator, class_name: 'User', optional: true
  has_many :wiki_nodes, foreign_key: :space_id, dependent: :destroy

  validates :name, presence: true, length: { within: 1..255 }
  validates :path, :repo_id, presence: true

  before_save :strip_emoji_in_name
  before_destroy :set_path_with_namespace
  after_destroy :remove_wiki_repo

  def wiki
    @wiki ||= Gitskiff::Wiki.new(self)
  end

  def create_doc(user = nil)
    wiki.init_repo(user || creator)
  end

  def storages = repo.storages

  def disk_path
    return nil unless id

    hash = Digest::SHA2.hexdigest(id.to_s)
    "#{StoragesAndDiskPath::WIKIS_REPOSITORY_PATH_PREFIX}/#{hash[0..1]}/#{hash[2..3]}/#{hash}"
  end

  def gl_repository = "wiki_space-#{id}"
  def root_git_path = ''
  def path_with_namespace = @path_with_namespace ||= "#{repo.path_with_namespace}.wiki"
  def full_path = repo.path_with_namespace
  def public_to?(user) = repo.public_to?(user)

  # access: 'read' (Repo Viewer and above), 'write' — creating a page — (Repo
  # Developer and above), 'update' / 'delete' — an existing page — (Repo
  # Maintainer and above, or the page's creator with Repo Developer: the
  # caller's block, given to RepoPolicy#update_wiki!)
  def can?(access, user, &block)
    policy = RepoPolicy.new(user, repo)
    case access.to_s
    when 'read'   then policy.read_wiki?
    when 'update' then policy.update_wiki!(&block)
    when 'delete' then policy.destroy_wiki!(&block)
    else               policy.write_wiki?
    end
  end

  def self.init_for_repo(repo, creator_id: nil, params: {})
    return repo.wiki_space if repo.wiki_space.present?

    create!(repo_id: repo.id, team_id: repo.team_id, name: repo.name,
      path: repo.path, space_path: '', creator_id: creator_id || repo.creator_id)
  rescue ActiveRecord::RecordNotUnique
    repo.wiki_space
  end

  private

  def strip_emoji_in_name
    self.name &&= name.strip_emoji
  end

  def set_path_with_namespace
    @path_with_namespace = path_with_namespace
  end

  def remove_wiki_repo
    wiki.repository.remove
  end
end
