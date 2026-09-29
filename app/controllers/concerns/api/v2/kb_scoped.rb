# frozen_string_literal: true

# Team knowledge base endpoints (include after Api::V2::TeamScoped). Entries
# the user cannot read answer 404; permission failures raised by the shared
# KnowledgeBases services answer 403, other service errors 422.
module Api::V2::KbScoped
  extend ActiveSupport::Concern

  # API entry type => WikiEntry#entry_type
  ENTRY_TYPES = { 'folder' => 'Folder', 'doc' => 'WikiSpace', 'attachment' => 'AttachFile' }.freeze

  # Malformed body / query value (message = the param name)
  InvalidParam = Class.new(StandardError)
  # The entry was created by someone else (API writes are creator-only)
  NotCreator = Class.new(StandardError)

  included do
    # Names, not constants: the service errors live in the services' base
    # files, which are not autoloadable by constant name
    rescue_from 'KnowledgeBases::DocFileError', 'Repos::Wikis::ValidationError', 'Repos::Wikis::ConflictError',
                with: :kb_validation_failed
    rescue_from InvalidParam, with: :kb_invalid_param
    # Declared last so it wins over its DocFileError superclass
    rescue_from 'KnowledgeBases::PermissionError', NotCreator, with: :kb_forbidden
  end

  private

  # Live entry of the given type (nil = any) visible to the user, else 404
  def readable_entry!(id, entry_type = nil)
    entries = @team.wiki_entries.without_deleted
    entries = entries.where(entry_type:) if entry_type
    entry = entries.find(id)
    visible = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries(entries.where(id: entry.id)).any?
    raise ActiveRecord::RecordNotFound unless visible && entry.has_read_auth?(current_user)

    entry
  end

  # parent_id of a create / move body: 0 (root) or a readable folder, else 404.
  # Write access to it is checked by the services.
  def target_parent_id
    parent_id = Integer(params[:parent_id].presence || 0, exception: false)
    raise InvalidParam, 'parent_id' if parent_id.nil? || parent_id.negative?

    readable_entry!(parent_id, 'Folder') if parent_id.positive?
    parent_id
  end

  def entry_service(extra = {})
    KnowledgeBases::EntryService.new(@team, current_user, extra)
  end

  # The API only lets the creator change or delete an entry, on top of the
  # Web permissions the services check
  def ensure_creator!(entry)
    return if entry.creator_id == current_user.id

    raise NotCreator, 'Only the creator can modify this entry'
  end

  # Rename (name) and / or move (parent_id), whichever keys the body has
  def rename_and_move!(entry)
    ensure_creator!(entry)
    parent_id = target_parent_id if params.key?(:parent_id)
    WikiEntry.transaction do
      entry = entry_service.move_entry(entry, target_parent_id: parent_id) if params.key?(:parent_id)
      entry = entry_service(name: params[:name]).update_entry(entry) if params.key?(:name)
    end
    entry
  end

  def kb_validation_failed(exception)
    validation_failed(exception.message)
  end

  def kb_forbidden(exception)
    render_error(exception.message, :forbidden)
  end

  def kb_invalid_param(exception)
    validation_failed("#{exception.message} is invalid", { exception.message => [ 'is invalid' ] })
  end
end
