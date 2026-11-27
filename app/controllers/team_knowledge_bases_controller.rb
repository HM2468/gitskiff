# frozen_string_literal: true

class TeamKnowledgeBasesController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'knowledge_base' }

  SUB_SCOPES = %w[all recently_updated my_docs recycle_bin].freeze

  def index
    @sub = SUB_SCOPES.include?(params[:sub].to_s) ? params[:sub].to_s : 'all'
    @can_write = can?(current_user, :global_create_wiki, @team)

    case @sub
    when 'all'
      @root_entries = entry_service(parent_id: 0).level
    when 'recently_updated'
      @flat_entries = entry_service.recent_document_list.limit(PAGE_SIZE_MD)
    when 'my_docs'
      @flat_entries = entry_service(scope: 'create_by_me').get_entries.limit(PAGE_SIZE_XL)
      @draft_entry_ids = doc_service.draft_entry_ids
    when 'recycle_bin'
      @flat_entries    = entry_service.recycle_list.limit(PAGE_SIZE_XL)
      @recycle_counts  = entry_service.recycle_item_counts(@flat_entries)
    end

    @kb_empty = @team.wiki_entries.without_deleted.none?
    @open_doc = find_readable_entry(params[:doc]) if params[:doc].present?
  end

  # GET /:team/kb/entries/:id/children — lazy-loads one tree level as JSON.
  # deleted=1 answers the recycled children of a recycle bin folder instead,
  # as rendered rows (the bin's own row partial, appended in place by kb-tree).
  def children
    if params[:deleted] == '1'
      entries = entry_service(parent_id: params[:id]).recycle_list
      return render partial: 'team_knowledge_bases/flat_row', collection: entries, as: :entry,
                    locals: { sub: 'recycle_bin', draft_entry_ids: [], recycle_counts: entry_service.recycle_item_counts(entries) }
    end

    entries = entry_service(parent_id: params[:id]).level
    @entries_with_children = @team.wiki_entries.without_deleted.where(parent_id: entries.map(&:id)).distinct.pluck(:parent_id).to_set
    render json: entries.map { |entry| entry_json(entry) }
  end

  def create_folder
    entry = entry_service.create_folder(name: params[:name], parent_id: params[:parent_id])
    render json: { message: t('knowledge_base.messages.folder_created'), entry: entry_json(entry) }
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  def create_space
    document = KnowledgeBases::SpaceService.new(@team, current_user)
      .create_document!(name: params[:name], parent_id: params[:parent_id])
    render json: { message: t('knowledge_base.messages.doc_created'), entry: entry_json(document.wiki_entry) }
  rescue KnowledgeBases::DocFileError, ActiveRecord::RecordInvalid => e
    render json: { error: e.message }, status: 422
  end

  def update_entry
    entry = find_writable_entry!
    entry = entry_service(name: params[:name]).update_entry(entry)
    render json: { message: t('knowledge_base.messages.renamed'), entry: entry_json(entry) }
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  def move_entry
    entry = find_writable_entry!
    entry = entry_service.move_entry(entry, target_parent_id: params[:target_parent_id])
    render json: { message: t('knowledge_base.messages.moved'), entry: entry_json(entry) }
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  # DELETE /:team/kb/entries/:id — a folder goes to the recycle bin with
  # everything in it, a document alone, an attachment is deleted for good.
  def destroy_entry
    entry = find_writable_entry!
    case entry.entry_type
    when 'Folder'
      entry_service.delete_folder_tree(entry)
    when 'Document'
      entry_service.delete_document_entry(entry)
    else
      entry_service.delete_attach_file(entry)
    end
    render json: { message: t('knowledge_base.messages.deleted') }
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  def restore_entry
    entry = @team.wiki_entries.only_deleted.find(params[:id])
    entry_service.restore_entry(entry)
    render json: { message: t('knowledge_base.messages.restored') }
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  # DELETE /:team/kb/entries/:id/purge — deletes a recycled entry for good,
  # a folder with everything recycled under it. Live entries are only ever
  # recycled from the Web.
  def purge_entry
    entry = @team.wiki_entries.only_deleted.find(params[:id])
    entry_service.purge!(entry)
    render json: { message: t('knowledge_base.messages.purged') }
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  def search
    service = Search::KnowledgeBases::FullTextService.new(
      team: @team, user: current_user, q: params[:q], page: params[:page], per_page: params[:per_page]
    )
    results = service.call
    response.set_header('X-Has-More', service.has_more.to_s)
    render json: results.map { |result|
      entry_json(result[:entry], has_children: result[:has_children])
        .merge(result.slice(:headline, :title_html, :breadcrumb, :match))
    }
  end

  # GET /:team/kb/docs/:id — content pane (turbo frame).
  # Recycled docs stay previewable (read-only); every mutation path elsewhere
  # scopes to without_deleted, so this is view-only by construction.
  def show_doc
    entry = @team.wiki_entries.documents.find(params[:id])
    result = doc_service.show(entry)
    @entry = result[:entry]
    @rendered = result[:rendered]
    @search_mark = build_search_mark
    @in_recycle_bin = entry.deleted_at.present?
    @breadcrumbs = @in_recycle_bin ? [] : entry_service.breadcrumb_data(entry.parent_id)
    @can_edit = !@in_recycle_bin && entry.can_write?(current_user)
    @can_write = can?(current_user, :global_create_wiki, @team)
    render partial: 'team_knowledge_bases/doc', layout: false
  rescue KnowledgeBases::DocFileError
    render_403
  end

  def edit_doc
    entry = @team.wiki_entries.without_deleted.documents.find(params[:id])
    result = doc_service.edit(entry)
    @entry = result[:entry]
    @content = result[:content]
    @lock_version = result[:document].lock_version
    @draft_restored = result[:draft_restored]
    @is_new_doc = result[:is_new]
    render partial: 'team_knowledge_bases/doc_edit', layout: false
  rescue KnowledgeBases::DocFileError
    render_403
  end

  def update_doc
    entry = @team.wiki_entries.without_deleted.documents.find(params[:id])
    if params[:draft].present?
      doc_service.save_draft(entry, content: params[:content])
      render json: { message: t('knowledge_base.messages.draft_saved') }
    else
      doc_service.update(entry, content: params[:content], lock_version: params.require(:lock_version))
      render json: { message: t('knowledge_base.messages.doc_saved') }
    end
  rescue ActiveRecord::StaleObjectError
    render json: { error: t('knowledge_base.errors.edit_conflict') }, status: :conflict
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  rescue KnowledgeBases::DocFileError => e
    render json: { error: e.message }, status: 422
  end

  private

  def build_search_mark
    text = Nokogiri::HTML5.fragment(@rendered.to_s).xpath('.//text()[not(ancestor::button)]').map(&:text).join(' ')
    Search::Query.new(params[:q].to_s).mark_values(text)
  end

  def entry_service(extra = {})
    KnowledgeBases::EntryService.new(@team, current_user, params.to_unsafe_h.merge(extra))
  end

  def doc_service
    KnowledgeBases::DocService.new(@team, current_user)
  end

  def find_writable_entry!
    entry = @team.wiki_entries.without_deleted.find(params[:id])
    unless entry.can_write?(current_user)
      raise KnowledgeBases::DocFileError, 'You do not have permission to write to the document'
    end
    entry
  end

  def find_readable_entry(id)
    entry = @team.wiki_entries.without_deleted.documents.find_by(id:)
    entry if entry&.can_read?(current_user)
  end

  def entry_json(entry, has_children: nil)
    {
      id: entry.id,
      name: entry.name,
      entry_type: entry.entry_type,
      parent_id: entry.parent_id,
      has_children: has_children.nil? ? (@entries_with_children ? @entries_with_children.include?(entry.id) : @team.wiki_entries.without_deleted.where(parent_id: entry.id).exists?) : has_children,
      can_write: entry.can_write?(current_user)
    }
  end
end
