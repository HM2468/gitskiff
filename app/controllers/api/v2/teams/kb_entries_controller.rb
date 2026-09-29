# frozen_string_literal: true

# Browse the team knowledge base tree: one level at a time, or by name.
# Same services and visibility as the Web TeamKnowledgeBasesController.
class Api::V2::Teams::KbEntriesController < Api::V2::BaseController
  include Api::V2::TeamScoped
  include Api::V2::KbScoped

  requires_scope 'team:read'

  # GET /api/v2/teams/:team_namespace/kb/entries
  # Children of parent_id (0 = root): pinned first, then folders, docs,
  # attachments, each by name
  def index
    type = params[:type].presence
    return invalid_enum(:type, ENTRY_TYPES.keys) if type && !ENTRY_TYPES.key?(type)

    entries = entry_service(parent_id: target_parent_id, file_type: ENTRY_TYPES[type], scope: 'root').level
    render_collection(entries.includes(:creator), as: :kb_entry)
  end

  # GET /api/v2/teams/:team_namespace/kb/search
  def search
    return validation_failed('q is required', { q: [ 'is missing' ] }) if params[:q].blank?

    render_collection(entry_service.search(params[:q]).includes(:creator), as: :kb_entry)
  end
end
