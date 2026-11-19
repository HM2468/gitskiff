# frozen_string_literal: true

module KnowledgeBases
  # Creates document content and navigation in a single PostgreSQL transaction.
  class SpaceService < BaseService
    def create_document!(name:, parent_id:)
      parent_id = parent_id.to_i
      ensure_write_on_parent!(parent_id)
      raise DocFileError, 'Document name cannot be blank' if name.blank?

      KbDocument.transaction do
        document = @team.kb_documents.create!(title: name, creator: current_user)
        entry = @team.wiki_entries.create!(
          name:, parent_id:, entry_type: 'Document', target_id: document.id,
          public: WikiEntry::INTERNAL, creator_id: current_user.id, repo_id: 0
        )
        record_activity(entry, OperateLogs::ActionCode::KB_DOC_CREATE)
        document
      end
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      raise DocFileError, 'A file with the same name already exists in this directory'
    end

    def create_sample_document
      KbDocument.transaction do
        document = create_document!(name: params[:name], parent_id: params[:parent_id])
        DocService.new(@team, current_user).update(document.wiki_entry,
          content: Rails.root.join('public/team_tickets/wiki.md').read)
        document
      end
    end
  end
end
