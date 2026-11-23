# frozen_string_literal: true

module KnowledgeBases
  # Manages the WikiEntry tree (folders, documents, attachments) within a team KB.
  # Entry-level metadata is independent of document content storage.
  class EntryService < BaseService
    KB_ENTRY_TYPES = %w[Document Folder AttachFile].freeze

    def get_entries
      if params[:directory].present? && params[:directory].to_i > 0
        parent_entry = @team.wiki_entries.find_by(id: params[:directory])
        return WikiEntry.none if parent_entry.present? && !parent_entry.has_read_auth?(current_user)
      end

      scope   = params[:scope]
      entries = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries

      entries = scope == 'recycle' ? entries.only_deleted : entries.without_deleted
      entries = entries.where(parent_id: params[:directory].to_i) if scope == 'root' || params[:directory].present?

      if scope.blank?
        entries = entries.documents
      else
        case scope
        when 'create_by_me'
          entries = entries.where(entry_type: %w[Document AttachFile])
                           .where('wiki_entries.creator_id = ?', current_user.id)
        when 'my_collection'
          node_ids = current_user.file_collections.where(team_id: @team.id).pluck(:node_id)
          entries  = @team.wiki_entries.where(id: node_ids)
        when 'attach_file'
          entries = entries.attach_files
          entries = entries.where('wiki_entries.name LIKE ?', "%#{params[:search]}%") if params[:search].present?
        when 'recycle'
          entries = @team.wiki_entries
          entries = entries.where(parent_id: params[:directory]) if params[:directory].present?
          entries = entries.where(creator_id: current_user.id) unless can?(current_user, :global_read_wiki, @team)
          entries = entries.only_deleted
          entries = filter_by_recycle(entries) if params[:directory].to_i.zero?
        end
      end

      entries_sort_filter(entries.where(entry_type: KB_ENTRY_TYPES))
    end

    def level(with_deleted: false)
      if params[:parent_id].present? && params[:parent_id].to_i > 0
        parent_entry = @team.wiki_entries.find_by(id: params[:parent_id])
        return WikiEntry.none if parent_entry.present? && !parent_entry.has_read_auth?(current_user)
      end

      entries = @team.wiki_entries
      entries = with_deleted ? entries.only_deleted : entries.without_deleted
      entries = entries.where(parent_id: params[:parent_id].to_i)
      entries = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries(entries)
      entries = filter_entry_type(entries)
      entries_sort_filter(entries)
    end

    def recycle_list
      entries = @team.wiki_entries.only_deleted.order(deleted_at: :desc)
      entries = entries.where(parent_id: params[:parent_id]) if params[:parent_id].present?
      entries = entries.where(creator_id: current_user.id) unless can?(current_user, :global_read_wiki, @team)
      entries = filter_by_recycle(entries) if params[:parent_id].to_i.zero?
      entries = filter_entry_type(entries)
      entries_sort_filter(entries)
    end

    def update_entry(wiki_entry)
      unless wiki_entry.can_write?(current_user)
        raise PermissionError, 'You do not have permission to write to the document'
      end
      if wiki_entry.attach_file? && params[:attach_file].present?
        return update_attach_file(wiki_entry)
      end
      raise DocFileError, 'Name cannot be blank' if params[:name].blank?

      if !wiki_entry.attach_file? && @team.wiki_entries
           .where(name: params[:name], entry_type: wiki_entry.entry_type, parent_id: wiki_entry.parent_id)
           .where.not(id: wiki_entry.id).exists?
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      WikiEntry.transaction do
        @team.kb_documents.lock.find(wiki_entry.target_id) if wiki_entry.document?
        old_name = wiki_entry.name
        unless wiki_entry.update(name: params[:name])
          raise DocFileError, 'A file with the same name already exists in this directory'
        end
        if wiki_entry.saved_change_to_name?
          record_activity(wiki_entry, OperateLogs::ActionCode::KB_DOC_RENAME,
                          before_change_value: old_name, after_change_value: wiki_entry.name)
        end
      end

      wiki_entry
    rescue ActiveRecord::RecordNotUnique
      raise DocFileError, 'A file with the same name already exists in this directory'
    end

    def delete_attach_file(wiki_entry)
      raise DocFileError, 'You do not have permission to write to the document' unless can?(current_user, :destroy, wiki_entry)
      wiki_entry.target.destroy
    end

    def delete_document_entry(wiki_entry)
      raise DocFileError, 'Invalid File' unless wiki_entry.document? && wiki_entry.target
      raise DocFileError, 'You do not have permission to write to the document' unless can?(current_user, :destroy, wiki_entry)

      WikiEntry.transaction do
        wiki_entry.move_to_recycle
        record_activity(wiki_entry, OperateLogs::ActionCode::KB_DOC_MOVE_TO_TRASH)
      end
    end

    def delete_folder(wiki_entry)
      raise DocFileError, 'You do not have permission to delete this folder' unless can?(current_user, :destroy, wiki_entry)
      wiki_entry.destroy
    end

    # Permanent delete (API). Only the entry's creator may delete it, whatever
    # their team role. Folders must have no live children. A document drops
    # its entry and content together in one database transaction.
    def hard_destroy!(wiki_entry)
      unless wiki_entry.creator_id == current_user.id
        raise PermissionError, 'Only the creator can delete this entry'
      end

      case wiki_entry.entry_type
      when 'Folder'
        if @team.wiki_entries.without_deleted.where(parent_id: wiki_entry.id).exists?
          raise DocFileError, 'Folder is not empty'
        end
        wiki_entry.destroy!
      when 'Document'
        WikiEntry.transaction do
          document = @team.kb_documents.lock.find_by(id: wiki_entry.target_id)
          wiki_entry.destroy!
          document&.destroy!
        end
      else
        raise DocFileError, 'Attachments cannot be deleted here'
      end
    end

    def create_folder(name:, parent_id:)
      parent_id = parent_id.to_i
      ensure_write_on_parent!(parent_id)
      raise DocFileError, 'Folder name cannot be blank' if name.blank?

      if @team.wiki_entries.without_deleted
              .where(name:, entry_type: 'Folder', parent_id:).exists?
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      @team.wiki_entries.create!(
        name:, entry_type: 'Folder', parent_id:,
        creator_id: current_user.id, repo_id: 0
      )
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      raise DocFileError, 'A file with the same name already exists in this directory'
    end

    def move_entry(wiki_entry, target_parent_id:)
      target_parent_id = target_parent_id.to_i
      raise PermissionError, 'You do not have permission to move this entry' unless can?(current_user, :destroy, wiki_entry)
      return wiki_entry if wiki_entry.parent_id == target_parent_id

      ensure_write_on_parent!(target_parent_id)
      validate_move_target!(wiki_entry, target_parent_id)

      if @team.wiki_entries.without_deleted
              .where(name: wiki_entry.name, entry_type: wiki_entry.entry_type, parent_id: target_parent_id)
              .where.not(id: wiki_entry.id).exists?
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      before_folder = folder_label(wiki_entry.parent_id)
      wiki_entry.update!(parent_id: target_parent_id)
      record_activity(wiki_entry, OperateLogs::ActionCode::KB_DOC_MOVE,
                      before_change_value: before_folder, after_change_value: folder_label(target_parent_id))
      wiki_entry
    end

    def restore_entry(wiki_entry)
      raise DocFileError, 'You do not have permission to restore this entry' unless can?(current_user, :destroy, wiki_entry)

      # If the original parent is gone (or itself deleted), restore to root.
      parent_alive = wiki_entry.parent_id.zero? ||
                     @team.wiki_entries.without_deleted.exists?(id: wiki_entry.parent_id)
      wiki_entry.update!(deleted_at: nil, parent_id: parent_alive ? wiki_entry.parent_id : 0)
      record_activity(wiki_entry, OperateLogs::ActionCode::KB_DOC_RESTORE)
      wiki_entry
    end

    def search(query)
      Search::KnowledgeBases::FullTextService.new(
        team: @team, user: current_user, q: query,
        page: params[:page], per_page: params[:per_page]
      ).call
    end

    def breadcrumb_data(parent_id)
      breadcrumbs = []
      loop do
        entry = @team.wiki_entries.folders.find_by(id: parent_id)
        break if entry.blank?
        breadcrumbs << entry
        parent_id = entry.parent_id
        break if parent_id.zero?
      end
      breadcrumbs.reverse.map { |e| { id: e.id, type: 'folder', name: e.name } }
    end

    def recent_edit_list
      entries = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries
      entries = entries.without_deleted
      entries = filter_entry_type(entries, true)

      @team.kb_documents.where(id: entries.documents.select(:target_id), updated_by_id: current_user.id)
           .order(updated_at: :desc)
    end

    def recent_document_list
      entries = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries
      entries.documents.without_deleted.order(updated_at: :desc)
    end

    def shared
      entry_ids = []
      access_levels = %w[read write]

      entry_ids += @team.wiki_entry_permissions
                        .where(target_type: 'User', target_id: current_user.id, access_level: access_levels)
                        .pluck(:entry_id).uniq

      return WikiEntry.none if entry_ids.blank?

      entries = WikiEntry.where(id: entry_ids)
      entries = filter_entry_type(entries)
      entries = entries.where('name LIKE ?', "%#{params[:search]}%") if params[:search].present?
      entries_sort_filter(entries)
    end

    private

    # A node must never be moved into itself or any of its descendants.
    def validate_move_target!(wiki_entry, target_parent_id)
      raise DocFileError, 'Cannot move an entry into itself' if wiki_entry.id == target_parent_id

      cursor = target_parent_id
      until cursor.zero?
        raise DocFileError, 'Cannot move an entry into its own subtree' if cursor == wiki_entry.id

        cursor = @team.wiki_entries.where(id: cursor).pick(:parent_id).to_i
      end
    end

    def update_attach_file(wiki_entry)
      attach_file   = wiki_entry.target
      update_params = params[:attach_file].slice(:name, :repo_id, :parent_id)
      parent_id     = update_params.delete(:parent_id).to_i

      unless wiki_entry.update(name: update_params[:name], parent_id:)
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      attach_file.updated_by = current_user
      attach_file.update(update_params)
      attach_file.wiki_entry
    end

    # Team KB entries are only these types; anything else (e.g. legacy
    # WikiSpace rows from the Gitaly-backed KB) can't be opened, so it is
    # never listed.
    def filter_entry_type(entries, is_tile = false)
      entries = entries.where(entry_type: KB_ENTRY_TYPES)
      if params[:file_type].present? && KB_ENTRY_TYPES.include?(params[:file_type])
        entries = entries.where(entry_type: params[:file_type])
      elsif %w[create_by_me attach_file].include?(params[:scope])
        entries = entries.where.not(entry_type: 'Folder')
      end
      entries
    end

    def filter_by_recycle(entries)
      folder_ids = entries.select(&:folder?).map(&:id)
      file_ids   = entries.select { |e| !folder_ids.include?(e.parent_id) }.map(&:id)
      entries.where(id: folder_ids + file_ids)
    end

    def entries_sort_filter(entries)
      filter_keys   = %w[name updated_at created_at creator_id public]
      filter_values = %w[asc desc]

      if params[:sort].present? && params[:direction].present? && filter_values.include?(params[:direction]) &&
         filter_keys.include?(params[:sort])
        entries = entries.order("wiki_entries.#{params[:sort]} #{params[:direction]}")
      else
        case params[:scope]
        when 'root', 'recycle'
          entries = entries.order(Arel.sql("wiki_entries.is_top DESC, CASE WHEN wiki_entries.entry_type = 'Folder' THEN 0 WHEN wiki_entries.entry_type = 'Document' THEN 1 ELSE 2 END, wiki_entries.name ASC, wiki_entries.updated_at DESC"))
        else
          entries = entries.order('wiki_entries.is_top DESC, wiki_entries.updated_at DESC')
        end
      end
      entries
    end
  end
end
