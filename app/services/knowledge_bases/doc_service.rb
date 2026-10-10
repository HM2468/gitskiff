# frozen_string_literal: true

module KnowledgeBases
  # Reads and writes the content of a team KB document (a WikiSpace entry).
  # v1 treats the space's first file node as the document body.
  class DocService < BaseService
    include MarkupHelper

    DRAFT_TTL = 1.week

    def show(wiki_entry)
      ensure_read!(wiki_entry)
      space, node = resolve_doc(wiki_entry)

      rendered = ''
      if node
        page = space.wiki.get_wiki_page(node.git_path, sha: Gitskiff::Wiki::BRANCH, type: :blob)
        rendered = page ? markup(page.filename, page.content, pipeline: :wiki, commonmarker_opts: [:HARDBREAKS]) : ''
      end

      { entry: wiki_entry, space:, node:, rendered: }
    end

    # Raw Markdown of the document ('' until it is first saved)
    def source(wiki_entry)
      ensure_read!(wiki_entry)
      _space, node = resolve_doc(wiki_entry)
      node&.content.to_s
    end

    def edit(wiki_entry)
      ensure_write!(wiki_entry)
      space, node = resolve_doc(wiki_entry)

      draft = read_draft(wiki_entry)
      content = draft || (node ? node.content.to_s : TeamTemplates::Resolver.new(@team).content(TeamTemplate::KIND_KB_DOC))
      # No wiki node yet = the doc has never been saved; only then are drafts
      # offered (a saved doc's safety net is git history, not a draft).
      { entry: wiki_entry, space:, node:, content:, draft_restored: draft.present?, is_new: node.nil? }
    end

    def update(wiki_entry, content:)
      ensure_write!(wiki_entry)
      space, node = resolve_doc(wiki_entry)

      if node
        Repos::Wikis::WikiService.new(@team, current_user, space,
          wiki: { sort_id: node.id, new_title: node.name, content:, force: 1,
                  last_edit_time: node.last_updated_at.to_s }).update
      else
        Repos::Wikis::WikiService.new(@team, current_user, space,
          title: wiki_entry.name, parent_id: 0, type: 'file', content:).create
      end

      clear_draft(wiki_entry)
      wiki_entry.touch
      record_activity(wiki_entry, OperateLogs::ActionCode::KB_DOC_UPDATE_CONTENT)
      wiki_entry
    end

    # -- drafts (Redis-backed, 1 week TTL, no schema change) -------------------

    def save_draft(wiki_entry, content:)
      ensure_write!(wiki_entry)
      _space, node = resolve_doc(wiki_entry)
      raise DocFileError, 'Drafts are only available for unsaved documents' if node

      Rails.cache.write(draft_key(wiki_entry), content, expires_in: DRAFT_TTL)
    end

    def read_draft(wiki_entry)
      Rails.cache.read(draft_key(wiki_entry))
    end

    def clear_draft(wiki_entry)
      Rails.cache.delete(draft_key(wiki_entry))
    end

    def draft_entry_ids
      # Used by the "My Docs" view to badge entries with unsaved drafts.
      @team.wiki_entries.without_deleted.spaces.where(creator_id: current_user.id)
           .filter_map { |e| e.id if Rails.cache.exist?(draft_key(e)) }
    end

    private

    def draft_key(wiki_entry)
      "kb_draft:#{@team.id}:#{wiki_entry.id}:#{current_user.id}"
    end

    def resolve_doc(wiki_entry)
      raise DocFileError, 'Not a document' unless wiki_entry.entry_type == 'WikiSpace'

      space = wiki_entry.target
      raise DocFileError, 'Document space is missing' if space.blank?

      node = space.wiki_nodes.where(node_type: 'file').order(:id).first
      [space, node]
    end

    def ensure_read!(wiki_entry)
      unless wiki_entry.can_read?(current_user)
        raise PermissionError, 'You do not have permission to read this document'
      end
    end

    def ensure_write!(wiki_entry)
      unless wiki_entry.can_write?(current_user)
        raise PermissionError, 'You do not have permission to write to the document'
      end
    end
  end
end
