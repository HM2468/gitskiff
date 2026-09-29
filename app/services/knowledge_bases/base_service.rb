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
