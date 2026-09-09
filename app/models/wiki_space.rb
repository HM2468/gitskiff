# frozen_string_literal: true

# WikiSpace — one wiki unit, always backed by a real Repo's wiki git repository.
#
# Repo Wiki:  repo is the user-visible repo; space_path = "" (wiki root).
# Team KB:    repo is a KnowledgeBase (type='KnowledgeBase', invisible);
#             space_path = "docs/{path}" (subdirectory prefix inside shared KB repo).
#             Multiple WikiSpaces can share the same KnowledgeBase repo.
#
# team_kb?/repo_wiki? exist solely to pick a storage route (disk_path, path
# naming, wiki_entry repo_id) — they are not a signal that WikiSpace has two
# business forms. Repos::Wikis::* services must not branch on these; the one
# accepted exception is WikiService#create forcing a repo wiki to stay flat
# (no folders, no nesting) regardless of caller input.
# == Schema Information
#
# Table name: wiki_spaces
#
#  id                                                                                         :bigint(8)        not null, primary key
#  description                                                                                :text
#  last_updated_at                                                                            :datetime
#  name                                                                                       :string           not null
#  path                                                                                       :string           not null
#  space_path(Directory prefix inside wiki repo. '' for repo wiki, 'docs/{path}' for team KB) :string           default(""), not null
#  created_at                                                                                 :datetime         not null
#  updated_at                                                                                 :datetime         not null
#  category_id(wiki subgroup / category)                                                      :integer          default(0)
#  creator_id                                                                                 :integer
#  repo_id                                                                                    :integer          not null
#  team_id                                                                                    :integer          not null
#
# Indexes
#
#  idx_wiki_spaces_repo           (repo_id)
#  idx_wiki_spaces_team           (team_id)
#  uq_wiki_spaces_team_path_repo  (team_id,path,repo_id) UNIQUE
#
class WikiSpace < ActiveRecord::Base
  WIKI_SUFFIX = '.team.wiki'

  attr_accessor :updated_by

  # Team KB spaces are backed by a KnowledgeBase, which Repo's default scope hides.
  belongs_to :repo, -> { unscope(where: :type) }
  belongs_to :team
  belongs_to :creator,  class_name: 'User', foreign_key: :creator_id, optional: true

  has_one  :wiki_entry, -> { where(entry_type: 'WikiSpace') }, foreign_key: :target_id,
           class_name: 'WikiEntry', primary_key: :id
  has_many :wiki_nodes, foreign_key: :space_id, dependent: :destroy

  validates :name,    presence: true, length: { within: 1..255 }
  validates :path,    presence: true
  validates :repo_id, presence: true

  before_save    :strip_emoji_in_name
  before_destroy :set_path_with_namespace
  after_destroy  :remove_wiki_repo
  after_destroy  :cleanup_wiki_entry

  # type helpers

  def team_kb?   = repo.type == 'KnowledgeBase'
  def repo_wiki? = !team_kb?

  # Gitaly wiki object

  def wiki
    @wiki ||= Gitskiff::Wiki.new(self)
  end

  def create_doc(user = nil)
    wiki.init_repo(user || creator)
  end

  def storages
    repo.storages
  end

  # Team KB spaces all live in the team's hidden KnowledgeBase repo, separated by
  # space_path subdirectories. A repo wiki instead gets its own bare repo under
  # the 'wikis' prefix — storing it in the code repo would let wiki pages and
  # source files collide on the same branch.
  def disk_path
    return repo.disk_path if team_kb?
    return nil unless id

    hash = Digest::SHA2.hexdigest(id.to_s)
    "#{StoragesAndDiskPath::WIKIS_REPOSITORY_PATH_PREFIX}/#{hash[0..1]}/#{hash[2..3]}/#{hash}"
  end

  def gl_repository
    "wiki_space-#{id}"
  end

  # Root directory prefix for this space inside the wiki repo.
  # Repo wiki: "" (root). Team KB: "docs/api-guide" etc.
  def root_git_path
    space_path.presence || ''
  end

  def path_with_namespace
    @path_with_namespace ||=
      if repo_wiki?
        "#{repo.path_with_namespace}.wiki"
      else
        "#{team.path}/#{path}#{WIKI_SUFFIX}"
      end
  end

  def full_path
    repo_wiki? ? repo.path_with_namespace : "#{team.path}/#{path}"
  end

  # access control

  def all_public?
    if repo_wiki?
      repo.visibility_public?
    else
      wiki_entry.present? &&
        [ WikiEntry::READ_AND_READ, WikiEntry::WRITE_AND_READ ].include?(wiki_entry.public)
    end
  end

  def can?(access, user)
    if repo_wiki?
      policy = RepoPolicy.new(user, repo)
      access.to_s == 'read' ? policy.read_wiki? : policy.write_wiki?
    elsif wiki_entry.present?
      team_policy = TeamPolicy.new(user, team)
      if access.to_s == 'read'
        return true if team_policy.global_read_doc?
        wiki_entry.can_read?(user) && WikiSpacePolicy.new(user, self).read?
      else
        return true if team_policy.global_update_doc?
        wiki_entry.can_write?(user) && WikiSpacePolicy.new(user, self).read?
      end
    else
      false
    end
  end

  # class methods

  # Find a team KB wiki space by its path_with_namespace (ends with .team.wiki).
  # Used by git_api authentication to resolve the wiki repo subject.
  def self.find_by_path_with_namespace(pwn)
    # e.g. "acme/api-guide.team.wiki" -> team path "acme", space path "api-guide"
    return nil unless pwn.end_with?(WIKI_SUFFIX)
    stripped = pwn.delete_suffix(WIKI_SUFFIX)
    team_path, space_path = stripped.split('/', 2)
    return nil if team_path.blank? || space_path.blank?

    team = Team.find_by(path: team_path)
    return nil unless team

    team.wiki_spaces.find_by(path: space_path)
  end

  # Initialize a repo's built-in wiki space.
  def self.init_for_repo(repo, creator_id: nil, params: {})
    return repo.wiki_space if repo.wiki_space.present?

    begin
      ws = create!(
        repo_id:    repo.id,
        team_id:    repo.team_id,
        name:       repo.name,
        path:       repo.path,
        space_path: '',
        creator_id: creator_id || repo.creator_id
      )
      if ws.team.present?
        entry = ws.send(:create_wiki_entry!, params)
        entry.related_access_to(repo, 'write') if entry.present?
      end
      ws
    rescue ActiveRecord::RecordNotUnique
      repo.wiki_space
    end
  end

  # Initialize a team KB wiki space.
  # team.knowledge_base is created on demand (invisible system repo).
  def self.init_for_team_kb(team, name:, path:, creator:, parent_id: 0)
    kb_repo = KnowledgeBase.init_for_team(team, creator)

    begin
      ws = create!(
        repo_id:    kb_repo.id,
        team_id:    team.id,
        name:,
        path:,
        space_path: "docs/#{path}",
        creator_id: creator.id
      )
      ws.send(:create_wiki_entry!, parent_id:)
      ws
    rescue ActiveRecord::RecordNotUnique
      team.wiki_spaces.find_by(path:)
    end
  end

  private

  def strip_emoji_in_name
    self.name &&= name.strip_emoji
  end

  def set_path_with_namespace
    @path_with_namespace = path_with_namespace
  end

  # A repo wiki owns its git repo outright. Team KB spaces share the team's
  # KnowledgeBase repo, so it may only be dropped once the last one is gone.
  def remove_wiki_repo
    return wiki.repository.remove unless team_kb?
    return if WikiSpace.where(repo_id: repo_id).exists?

    wiki.repository.remove
  end

  def cleanup_wiki_entry
    WikiEntry.where(entry_type: 'WikiSpace', target_id: id).each(&:destroy)
  end

  def create_wiki_entry!(options = {})
    return if wiki_entry.present?

    params = {
      name:,
      parent_id:  options[:parent_id].to_i,
      entry_type: 'WikiSpace',
      target_id:  id,
      public:     WikiEntry::INTERNAL,
      creator_id:,
      repo_id:    repo_wiki? ? repo_id : 0
    }.merge(options.except(:parent_id))

    retry_index = 0
    while retry_index < 100
      begin
        return team.wiki_entries.create!(params)
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
        params[:name] = if retry_index.zero? && repo_wiki? && repo&.namespace
          "#{repo.namespace.path}_#{name}"
                        else
          "#{retry_index}_#{name}"
                        end
        retry_index += 1
      end
    end
  end
end
