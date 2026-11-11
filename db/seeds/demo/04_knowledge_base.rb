# Demo knowledge base: a root document plus folders, one nested, holding a
# few documents that explain the knowledge base itself.
#
# Documents are git-backed: writes go through Gitaly, whose hooks call the
# Rails internal API, so this runs from Seeder::DemoKnowledgeBase after Puma
# boots rather than inside db:migrate. It raises on failure, so the caller
# retries; documents that already have content are skipped, and a page an
# earlier run left in the repo is adopted as it is.

puts '==> Seeding demo knowledge base...'

alice = DemoSeed.users.fetch('demo-alice')
team  = DemoSeed.team
raise "demo team #{DemoSeed::TEAM_PATH} not found" unless team && alice

entries = KnowledgeBases::EntryService.new(team, alice)
spaces  = KnowledgeBases::SpaceService.new(team, alice)
docs    = KnowledgeBases::DocService.new(team, alice)

folder = lambda do |name, parent = nil|
  parent_id = parent&.id.to_i
  team.wiki_entries.without_deleted.folders.find_by(name:, parent_id:) ||
    entries.create_folder(name:, parent_id:)
end

document = lambda do |name, parent, content|
  parent_id = parent&.id.to_i
  entry = team.wiki_entries.without_deleted.spaces.find_by(name:, parent_id:) ||
          spaces.create_space!(name:, parent_id:).reload.wiki_entry
  space = entry.target
  # A space without a file node has never been saved (see DocService)
  return entry if space.wiki_nodes.where(node_type: 'file').exists?

  # The repo can outlive the database (a new database over the same
  # repositories directory, so the same hashed path): a page an earlier run
  # committed is adopted as it is instead of failing on "already exists"
  page = space.wiki.get_wiki_page("#{name}#{Gitskiff::WikiPage::EXTNAME}")
  if page
    space.wiki_nodes.create!(name: page.title, parent_id: 0, sort_order: 1, team_id: team.id,
                             creator_id: alice.id, editor_id: alice.id, node_type: 'unknown',
                             last_updated_at: Time.current).sync_path_from!(page)
  else
    docs.update(entry, content:)
  end
  entry
end

getting_started = folder.call('Getting started')
handbook        = folder.call('Team handbook')
engineering     = folder.call('Engineering', handbook)

document.call('Read me first', nil, <<~MD)
  # Welcome to #{DemoSeed::TEAM_NAME}

  This team was created on install to show Gitskiff with some data in it.
  Everything here explains the feature it uses:

  | Where | What it shows |
  |-------|---------------|
  | Tickets | One ticket per type, each describing a ticket feature |
  | Sprints | *Demo sprint*, running, holding all demo tickets |
  | Knowledge base | These documents: folders, nesting, Markdown |
  | Members | Five demo members — Alice (owner), Bob (manager), Carol (developer), Dave (member), Jenkins (contractor) |

  It is ordinary data: edit it into your own team, or delete it — the chore
  ticket *Remove the demo data when you are ready* lists the steps.
MD

document.call('Knowledge base basics', getting_started, <<~MD)
  # Knowledge base basics

  The knowledge base is the team's shared documentation.

  - **Folders** group documents and can nest — *Team handbook → Engineering*
    is an example. A **document** is a single Markdown page; see the
    *Markdown cheat sheet* next to this one.
  - **Move** a document or folder to reorganize the tree, and **search**
    finds documents by name.
  - **Discussion**: every document has its own comment thread.
  - **Recycle bin**: deleted documents and folders go there first and can be
    restored.
  - **Who can edit** follows the team role: Members and above write,
    Contractors only read.
MD

document.call('Markdown cheat sheet', getting_started, <<~MD)
  # Markdown cheat sheet

  **Bold**, *italic*, ~~strikethrough~~, `inline code` and
  [links](https://commonmark.org/help/). URLs like https://commonmark.org
  link themselves.

  ## Lists

  1. Numbered
  2. Lists
     - and nested bullets

  > Quotes, for callouts.

  ## Tables

  | Syntax | Result |
  |--------|--------|
  | `**text**` | **text** |
  | `` `code` `` | `code` |

  ## Code blocks

  ```ruby
  # Fenced blocks are highlighted by language
  def greet(name)
    "Hello, \#{name}!"
  end
  ```
MD

document.call('How we run sprints', engineering, <<~MD)
  # How we run sprints

  A starting point for your own process — edit it to match your team.

  1. **Plan**: Sprints → Planning. Move tickets from the backlog into the
     next sprint and estimate them with story points.
  2. **Start**: one sprint per team runs at a time.
  3. **Work**: update ticket states as work moves on; the sprint page shows
     progress by state.
  4. **Complete**: unfinished tickets roll over to the next sprint or go
     back to the backlog.

  *Demo sprint* in this team is running with five tickets — open it from
  Sprints to see the page described above.
MD

DemoSeed.log "knowledge base ready (#{team.wiki_entries.without_deleted.count} entries)"
