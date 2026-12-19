# frozen_string_literal: true

module KnowledgeBases
  ValidationError = Class.new(StandardError)
  DocFileError    = Class.new(StandardError)
  # The user may not perform the operation (API: 403; Web still treats it as
  # a DocFileError)
  PermissionError = Class.new(DocFileError)

  class BaseService < Teams::BaseService
    attr_accessor :team, :current_user, :params

    def initialize(team, current_user, params = {})
      @team         = team
      @current_user = current_user
      @params       = params.is_a?(ActionController::Parameters) ? params.with_indifferent_access : params.dup
    end

    private

    # Activity log of a KB doc (shown in its discussion panel); folders and
    # attachments keep none.
    def record_activity(wiki_entry, code, **opts)
      return unless wiki_entry&.document?

      OperateLogs::Writers.record(wiki_entry, user: current_user, action: code, **opts)
      action = case code
               when OperateLogs::ActionCode::KB_DOC_CREATE then Event::CREATED
               when OperateLogs::ActionCode::KB_DOC_MOVE_TO_TRASH then Event::DESTROYED
               else Event::UPDATED
               end
      data = if code == OperateLogs::ActionCode::KB_DOC_RENAME
               { document_rename: { before: opts[:before_change_value], after: opts[:after_change_value] } }
             end
      Events::Factory.create_activity(wiki_entry, action, current_user.id, data:)
    end

    # Name of a parent folder for the move log; nil is the KB root (the
    # presenter renders it in the viewer's locale)
    def folder_label(parent_id)
      return if parent_id.to_i.zero?

      @team.wiki_entries.find_by(id: parent_id)&.name
    end

    # Root entries need the team-wide create permission; otherwise the parent
    # must be a live, writable folder (documents are leaves).
    def ensure_write_on_parent!(parent_id)
      if parent_id.zero?
        unless can?(current_user, :global_create_wiki, @team)
          raise PermissionError, 'You do not have permission to write to the document'
        end
        return
      end

      parent = @team.wiki_entries.without_deleted.folders.find_by(id: parent_id)
      raise DocFileError, 'Target folder not found' if parent.blank?
      unless parent.can_write?(current_user)
        raise PermissionError, 'You do not have permission to write to the document'
      end
    end
  end
end
