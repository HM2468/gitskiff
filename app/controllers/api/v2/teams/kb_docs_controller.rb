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
    render_doc(readable_entry!(params[:id], 'Document'))
  end

  # POST /api/v2/teams/:team_namespace/kb/docs
  def create
    doc = nil
    WikiEntry.transaction do
      document = KnowledgeBases::SpaceService.new(@team, current_user)
        .create_document!(name: params[:name], parent_id: target_parent_id)
      doc = document.wiki_entry
      doc_service.update(doc, content: params[:content].to_s) if params.key?(:content)
    end

    response.headers['Location'] = api_v2_team_kb_doc_url(params[:team_namespace], doc.id)
    render_doc(doc, status: :created)
  end

  # PATCH /api/v2/teams/:team_namespace/kb/docs/:id
  def update
    doc = readable_entry!(params[:id], 'Document')
    # A failed content save rolls the rename / move back
    WikiEntry.transaction do
      ensure_creator!(doc)
      document = @team.kb_documents.lock.find(doc.target_id)
      if params.key?(:lock_version)
        version = params[:lock_version]
        raise InvalidParam, 'lock_version' unless version.is_a?(Integer) && version >= 0
        if version != document.lock_version
          raise ActiveRecord::StaleObjectError.new(document, 'update')
        end
      end
      doc = rename_and_move!(doc)
      doc_service.update(doc, content: params[:content].to_s) if params.key?(:content)
    end
    render_doc(doc.reload)
  rescue ActiveRecord::StaleObjectError
    render_error(I18n.t('knowledge_base.errors.edit_conflict'), :conflict)
  end

  # DELETE /api/v2/teams/:team_namespace/kb/docs/:id
  def destroy
    entry_service.hard_destroy!(readable_entry!(params[:id], 'Document'))
    head :no_content
  end

  private

  def doc_service
    KnowledgeBases::DocService.new(@team, current_user)
  end

  def render_doc(doc, status: :ok)
    document = doc_service.read(doc)
    render_resource(doc, as: :kb_entry, status:, with_traits: :doc,
                         context: { content: document.body, lock_version: document.lock_version })
  end
end
