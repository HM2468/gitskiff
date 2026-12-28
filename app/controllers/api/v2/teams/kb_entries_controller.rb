# frozen_string_literal: true

# Browse the team knowledge base tree: one level at a time, or by name.
# Same services and visibility as the Web Teams::KnowledgeBasesController.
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

    service = Search::KnowledgeBases::FullTextService.new(
      team: @team, user: current_user, q: params[:q], page: params[:page], per_page: params[:per_page]
    )
    results = service.call
    response.set_header('X-Has-More', service.has_more.to_s)
    links = []
    links << pagination_link(request.query_parameters, service.page + 1, :next) if service.has_more
    links << pagination_link(request.query_parameters, service.page - 1, :prev) if service.page > 1
    response.set_header('Link', links.join(', ')) if links.any?
    metadata = results.index_by { |result| result[:entry].id }
    render json: serialize(results.map { |r| r[:entry] }, as: :kb_entry,
      with_traits: :search, context: { search_results: metadata }).serialize
  end
end
