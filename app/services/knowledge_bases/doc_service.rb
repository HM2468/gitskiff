# frozen_string_literal: true

module KnowledgeBases
  # Team documents are database-backed; nothing of the knowledge base is
  # stored in Git.
  class DocService < BaseService
    include MarkupHelper
    DRAFT_TTL = 1.week

    def show(entry)
      ensure_read!(entry)
      document = resolve_doc(entry)
      { entry:, document:, rendered: markup('document.md', document.body, pipeline: :wiki) }
    end

    def source(entry)
      read(entry).body
    end

    # Return one snapshot for API content and its optimistic-lock version.
    def read(entry)
      ensure_read!(entry)
      resolve_doc(entry)
    end

    def edit(entry)
      ensure_write!(entry)
      document = resolve_doc(entry)
      is_new = document.content_saved_at.nil?
      draft = read_draft(entry) if is_new
      content = draft || (is_new ? TeamTemplates::Resolver.new(@team).content(TeamTemplate::KIND_KB_DOC) : document.body)
      { entry:, document:, content:, draft_restored: !draft.nil?, is_new: }
    end

    # Serialize saves; a missing version retains last-write-wins API behavior.
    def update(entry, content:, lock_version: nil)
      ensure_write!(entry)
      document = resolve_doc(entry)
      unless lock_version.nil?
        lock_version = Integer(lock_version.to_s, exception: false)
        if lock_version.nil? || lock_version.negative?
          raise DocFileError, I18n.t('knowledge_base.errors.invalid_lock_version')
        end
      end
      document.with_lock do
        if !lock_version.nil? && document.lock_version != lock_version.to_i
          raise ActiveRecord::StaleObjectError.new(document, 'update')
        end
        document.update!(body: content.to_s, updated_by: current_user, content_saved_at: Time.current)
        entry.touch
        record_activity(entry, OperateLogs::ActionCode::KB_DOC_UPDATE_CONTENT)
      end
      ActiveRecord.after_all_transactions_commit { clear_draft(entry) }
      entry
    end

    def save_draft(entry, content:)
      ensure_write!(entry)
      raise DocFileError, 'Drafts are only available for unsaved documents' if resolve_doc(entry).content_saved_at

      Rails.cache.write(draft_key(entry), content, expires_in: DRAFT_TTL)
    end

    def read_draft(entry)
      Rails.cache.read(draft_key(entry))
    end

    def clear_draft(entry)
      Rails.cache.delete(draft_key(entry))
    end

    def draft_entry_ids
      @team.kb_entries.without_deleted.documents
        .where(creator_id: current_user.id, target_id: @team.kb_documents.where(content_saved_at: nil).select(:id))
        .filter_map { |entry| entry.id if Rails.cache.exist?(draft_key(entry)) }
    end

    private

    def draft_key(entry)
      "kb_draft:#{@team.id}:#{entry.id}:#{current_user.id}"
    end

    def resolve_doc(entry)
      raise DocFileError, 'Not a document' unless entry.document? && entry.team_id == @team.id

      @team.kb_documents.find(entry.target_id)
    end

    def ensure_read!(entry)
      raise PermissionError, 'You do not have permission to read this document' unless entry.can_read?(current_user)
    end

    def ensure_write!(entry)
      raise PermissionError, 'You do not have permission to write to the document' unless entry.can_write?(current_user)
    end
  end
end
