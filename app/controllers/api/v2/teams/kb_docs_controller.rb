# frozen_string_literal: true

# Team knowledge base documents (Markdown). Deleting is permanent (no recycle
# bin) and only allowed to the document's creator.
class Api::V2::Teams::KbDocsController < Api::V2::BaseController
  include Api::V2::TeamScoped
  include Api::V2::KbScoped

  requires_scope 'team:read', only: :show
  requires_scope 'team:write', only: %i[create update destroy]

  # GET /api/v2/teams/:team_namespace/kb/docs/:id
  def show
    render_doc(readable_entry!(params[:id], 'WikiSpace'))
  end

  # POST /api/v2/teams/:team_namespace/kb/docs
  def create
    space = KnowledgeBases::SpaceService.new(@team, current_user)
                                      .create_space!(name: params[:name], parent_id: target_parent_id)
    # create_wiki_entry! runs after the has_one was first read (cached nil)
    doc = space.reload.wiki_entry
    doc_service.update(doc, content: params[:content].to_s) if params.key?(:content)

    response.headers['Location'] = api_v2_team_kb_doc_url(params[:team_namespace], doc.id)
    render_doc(doc, status: :created)
  end

  # PATCH /api/v2/teams/:team_namespace/kb/docs/:id
  def update
    doc = readable_entry!(params[:id], 'WikiSpace')
    # A failed content save rolls the rename / move back
    WikiEntry.transaction do
      doc = rename_and_move!(doc)
      doc_service.update(doc, content: params[:content].to_s) if params.key?(:content)
    end
    render_doc(doc.reload)
  end

  # DELETE /api/v2/teams/:team_namespace/kb/docs/:id
  def destroy
    entry_service.hard_destroy!(readable_entry!(params[:id], 'WikiSpace'))
    head :no_content
  end

  private

  def doc_service
    KnowledgeBases::DocService.new(@team, current_user)
  end

  def render_doc(doc, status: :ok)
    render_resource(doc, as: :kb_entry, status:, with_traits: :doc,
                         context: { content: doc_service.source(doc) })
  end
end
