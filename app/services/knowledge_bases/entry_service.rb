# frozen_string_literal: true

module KnowledgeBases
  # Manages the WikiEntry tree (folders, spaces, attachments) within a team KB.
  # Corresponds to old Wikis::FileService.
  class EntryService < BaseService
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
        entries = entries.spaces
      else
        case scope
        when 'create_by_me'
          entries = entries.where(entry_type: %w[WikiSpace AttachFile])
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
          entries = entries.where(creator_id: current_user.id) unless can?(current_user, :global_read_doc, @team)
          entries = entries.only_deleted
          entries = filter_by_recycle(entries) if params[:directory].to_i.zero?
        end
      end

      entries_sort_filter(entries)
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
      entries = entries.where(creator_id: current_user.id) unless can?(current_user, :global_read_doc, @team)
      entries = filter_by_recycle(entries) if params[:parent_id].to_i.zero?
      entries = filter_entry_type(entries)
      entries_sort_filter(entries)
    end

    def update_entry(wiki_entry)
      if wiki_entry.attach_file? && params[:attach_file].present?
        return update_attach_file(wiki_entry)
      end

      if !wiki_entry.attach_file? && @team.wiki_entries
           .where(name: params[:name], entry_type: wiki_entry.entry_type, parent_id: wiki_entry.parent_id)
           .where.not(id: wiki_entry.id).exists?
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      unless wiki_entry.update(name: params[:name])
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      wiki_entry
    rescue ActiveRecord::RecordNotUnique
      raise DocFileError, 'A file with the same name already exists in this directory'
    end

    def delete_attach_file(wiki_entry)
      raise DocFileError, 'You do not have permission to write to the document' unless can?(current_user, :destroy, wiki_entry)
      wiki_entry.target.destroy
    end

    def delete_space_entry(wiki_entry)
      wiki_space = wiki_entry.target
      raise DocFileError, 'Invalid File' if wiki_space.blank?
      raise DocFileError, 'You do not have permission to write to the document' unless can?(current_user, :destroy, wiki_entry)

      Doc::FileJob.perform_later('del', { wiki_space_id: wiki_space.id, user_id: current_user.id })
    end

    def delete_folder(wiki_entry)
      raise DocFileError, 'You do not have permission to delete this folder' unless can?(current_user, :destroy, wiki_entry)
      wiki_entry.destroy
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
      entries = entries.where(scrum_sprint_id: params[:scrum_sprint_id].to_i) if params[:scrum_sprint_id].present?
      entries = filter_entry_type(entries, true)

      space_ids  = entries.spaces.pluck(:target_id)
      wiki_nodes = @team.wiki_spaces.where(id: space_ids)
                        .flat_map(&:wiki_nodes)
                        .select { |n| n.editor_id == current_user.id || n.editing_user_id == current_user.id }
      wiki_nodes.sort_by { |n| -(n.updated_at&.to_i || 0) }
    end

    def recent_space_list
      entries = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries
      entries.spaces.without_deleted.order(updated_at: :desc)
    end

    def shared
      entry_ids = []
      access_levels = [WikiEntryPermission::AUTH_READ, WikiEntryPermission::AUTH_WRITE]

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

    def filter_entry_type(entries, is_tile = false)
      if params[:file_type].present? && %w[WikiSpace Folder AttachFile].include?(params[:file_type])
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
      entries = entries.where(scrum_sprint_id: params[:scrum_sprint_id].to_i) if params[:scrum_sprint_id].present?

      if params[:sort].present? && params[:direction].present? && filter_values.include?(params[:direction]) &&
         filter_keys.include?(params[:sort])
        entries = entries.order("wiki_entries.#{params[:sort]} #{params[:direction]}")
      else
        case params[:scope]
        when 'root', 'recycle'
          entries = entries.order("wiki_entries.is_top DESC, CASE WHEN wiki_entries.entry_type = 'Folder' THEN 0 WHEN wiki_entries.entry_type = 'WikiSpace' THEN 1 ELSE 2 END, wiki_entries.name ASC, wiki_entries.updated_at DESC")
        else
          entries = entries.order('wiki_entries.is_top DESC, wiki_entries.updated_at DESC')
        end
      end
      entries
    end
  end
end
