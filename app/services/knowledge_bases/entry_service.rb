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

    # The recycle bin: recycled entries as top-level rows — a listed folder's
    # children are hidden, the folder expands to them — or, for a parent_id,
    # that recycled folder's direct children whatever batch they belong to.
    def recycle_list
      entries = recycled_scope.order(deleted_at: :desc)
      entries = entries.where(parent_id: params[:parent_id]) if params[:parent_id].present?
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

    # Deletes a folder with everything in it: the folder and every live
    # descendant are recycled in one transaction, stamped with the same time
    # and each recording its path, so one restore brings the whole tree back.
    # Attachments under the folder keep their files — unlike a single
    # attachment delete, which is permanent.
    def delete_folder_tree(folder)
      raise DocFileError, 'You do not have permission to delete this folder' unless can?(current_user, :destroy, folder)

      subtree = subtree_of(folder)
      paths   = path_map(subtree)
      recycled_at = Time.current
      WikiEntry.transaction do
        subtree.each do |entry|
          next unless entry.deleted_at.nil?

          entry.move_to_recycle(at: recycled_at, path: paths[entry.id])
          record_activity(entry, OperateLogs::ActionCode::KB_DOC_MOVE_TO_TRASH)
        end
      end
      folder
    end

    # Permanent delete (API). Only the entry's creator may delete it, whatever
    # their team role. Folders must have no live children; everything recycled
    # under one goes with it, so no recycled row outlives its folder. A
    # document drops its entry and content together in one database
    # transaction, an attachment its file.
    def hard_destroy!(wiki_entry)
      unless wiki_entry.creator_id == current_user.id
        raise PermissionError, 'Only the creator can delete this entry'
      end

      case wiki_entry.entry_type
      when 'Folder'
        if @team.wiki_entries.without_deleted.where(parent_id: wiki_entry.id).exists?
          raise DocFileError, 'Folder is not empty'
        end
        WikiEntry.transaction { purge_subtree(wiki_entry) }
      when 'Document'
        WikiEntry.transaction { permanently_destroy(wiki_entry) }
      else
        raise DocFileError, 'Attachments cannot be deleted here'
      end
    end

    # Permanent delete from the recycle bin: the entry with its backing
    # record, a folder with everything recycled under it. Needs the same
    # permission as deleting or restoring the entry on the Web (hard_destroy!
    # is stricter: creator only) and a recycled entry — live entries are
    # only ever recycled here.
    def purge!(wiki_entry)
      raise DocFileError, 'You do not have permission to delete this entry' unless can?(current_user, :destroy, wiki_entry)
      raise DocFileError, 'Only recycled entries are deleted for good' unless wiki_entry.deleted?

      WikiEntry.transaction { purge_subtree(wiki_entry) }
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

    # Restores a recycled entry where it was — the recorded path is the
    # reference, whatever the restore order (see restore_parent_for): the
    # entry's own folder comes back first while it exists, otherwise the
    # ancestor path is rebuilt from deleted_path level by level (a live
    # folder of that name is reused, a missing one is created; no recorded
    # path: the root). A folder comes back with the descendants recycled
    # together with it (the same deleted_at), so the tree is whole again; an
    # item recycled on its own earlier stays in the recycle bin. A clash
    # with a live sibling renames the restored entry (folder included) with
    # a _restore_<timestamp> suffix.
    def restore_entry(wiki_entry)
      raise DocFileError, 'You do not have permission to restore this entry' unless can?(current_user, :destroy, wiki_entry)
      return wiki_entry unless wiki_entry.deleted?

      WikiEntry.transaction { restore_with_subtree(wiki_entry, Time.current) }
      wiki_entry
    end

    # Recycled descendants per recycled folder in `entries` — the recycle bin
    # lists a folder as one row, so the row can say how much is in it and
    # whether it expands.
    def recycle_item_counts(entries)
      folders = entries.select(&:folder?)
      return {} if folders.empty?

      children = Hash.new { |h, k| h[k] = [] }
      recycled_scope.pluck(:parent_id, :id).each { |parent_id, id| children[parent_id] << id }
      count = ->(id) { children[id].sum { |child| 1 + count.call(child) } }
      folders.to_h { |folder| [ folder.id, count.call(folder.id) ] }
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

    # The entry first, then its descendants level by level — recycled ones
    # included: a restore only touches the batch it was recycled with, a
    # permanent delete takes them all.
    def subtree_of(entry)
      subtree = [ entry ]
      level   = [ entry ]
      until level.empty?
        level = @team.wiki_entries.where(parent_id: level.map(&:id)).order(:id).to_a
        subtree.concat(level)
      end
      subtree
    end

    # recycle_path per entry of a subtree, built in one pass from the root
    # entry's own path instead of one ancestor walk per row.
    def path_map(subtree)
      paths = { subtree.first.id => subtree.first.recycle_path }
      subtree.drop(1).each do |entry|
        paths[entry.id] = [ paths[entry.parent_id], entry.name ].join(WikiEntry::PATH_SEPARATOR)
      end
      paths
    end

    # The entry, then the descendants recycled together with it.
    def restore_with_subtree(entry, at)
      recycled_at = entry.deleted_at
      restore_row(entry, at)
      record_activity(entry, OperateLogs::ActionCode::KB_DOC_RESTORE)
      return unless entry.folder?

      subtree_of(entry).drop(1).each do |descendant|
        next unless descendant.deleted_at == recycled_at

        descendant.update!(deleted_at: nil, deleted_path: nil)
        record_activity(descendant, OperateLogs::ActionCode::KB_DOC_RESTORE)
      end
    end

    # One row back where it belongs — its parent reused or rebuilt below, a
    # clash with a live sibling renamed — and nothing else with it.
    def restore_row(entry, at)
      parent_id = restore_parent_for(entry, at)
      entry.update!(deleted_at: nil, deleted_path: nil, parent_id:, name: restore_name(entry, parent_id, at))
    end

    # Where a restored entry goes. Its own folder always wins while it exists
    # — live, or recycled and the user may restore it (it comes back first,
    # renamed on a clash with a live namesake) — so the result does not
    # depend on the order the entries are restored in. Only when that folder
    # is gone, or recycled by someone the user cannot restore for, is the
    # recorded ancestor path rebuilt level by level from deleted_path; a row
    # without a recorded path (recycled before the column existed) goes to
    # the root.
    def restore_parent_for(entry, at)
      return 0 if entry.parent_id.zero?

      parent = @team.wiki_entries.find_by(id: entry.parent_id)
      if parent && (parent.deleted_at.nil? || can?(current_user, :destroy, parent))
        restore_row(parent, at) if parent.deleted?
        return parent.id
      end

      parent_id = 0
      entry.deleted_path_ancestors.each { |name| parent_id = restore_ancestor(name, parent_id, at) }
      parent_id
    end

    # One level of a rebuilt path: a live folder of that name is reused, a
    # recycled one the user may restore comes back on its own (the user
    # restored one item; the folder's batch stays in the bin), and anything
    # else — missing, or recycled by someone the user cannot restore for —
    # is created anew.
    def restore_ancestor(name, parent_id, at)
      live = @team.wiki_entries.folders.without_deleted.find_by(name:, parent_id:)
      return live.id if live

      folder = @team.wiki_entries.folders.only_deleted.where(name:, parent_id:).order(:id).find { |f| can?(current_user, :destroy, f) }
      if folder
        restore_row(folder, at)
        return folder.id
      end

      @team.wiki_entries.create!(name:, entry_type: 'Folder', parent_id:, creator_id: current_user.id, repo_id: 0).id
    end

    # Every recycled row the user may see in the bin: their own, or the whole
    # team's with the team-wide wiki read permission.
    def recycled_scope
      entries = @team.wiki_entries.only_deleted
      entries = entries.where(creator_id: current_user.id) unless can?(current_user, :global_read_wiki, @team)
      entries
    end

    # The entry keeps its name unless a live sibling of the same type took
    # it; then name_restore_<unix time>, with a counter should that be taken
    # too.
    def restore_name(entry, parent_id, at)
      return entry.name unless restore_name_taken?(entry.name, entry, parent_id)

      base      = "#{entry.name}_restore_#{at.to_i}"
      candidate = base
      n         = 1
      while restore_name_taken?(candidate, entry, parent_id)
        n += 1
        candidate = "#{base}_#{n}"
      end
      candidate
    end

    def restore_name_taken?(name, entry, parent_id)
      @team.wiki_entries.without_deleted.where(name:, entry_type: entry.entry_type, parent_id:).where.not(id: entry.id).exists?
    end

    # Everything under the entry, deepest first — recycled rows included —
    # so no row outlives its parent.
    def purge_subtree(entry)
      subtree_of(entry).reverse_each { |item| permanently_destroy(item) }
    end

    # Permanent delete of one entry with its backing record: a document drops
    # its content row, an attachment its file (which drops the entry too).
    def permanently_destroy(entry)
      case entry.entry_type
      when 'Document'
        document = @team.kb_documents.lock.find_by(id: entry.target_id)
        entry.destroy!
        document&.destroy!
      when 'AttachFile'
        entry.target ? entry.target.destroy : entry.destroy!
      else
        entry.destroy!
      end
    end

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
