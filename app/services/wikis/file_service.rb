# encoding: utf-8

module Wikis
  DocFileError = Class.new(StandardError)
  class FileService < Teams::BaseService
    attr_accessor :current_user, :team, :params

    def initialize(current_user, team, params = {})
      @current_user = current_user
      @team = team
      @params = params
    end

    def get_files
      if params[:directory].present? && params[:directory].to_i > 0
        parent_node = @team.wiki_entries.find_by(id: params[:directory])
        return WikiEntry.none if parent_node.present? && !parent_node.has_read_auth?(current_user)
      end

      scope = params[:scope]
      files = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries

      if scope == 'recycle'
        files = files.only_deleted
      else
        files = files.without_deleted
      end

      files = files.where(parent_id: params[:directory].to_i) if scope == 'root' || params[:directory].present?


      if scope.blank?
        files = files.join_wiki_infos.where('wiki_infos.repo_id = 0')
      else
        case scope
        when 'create_by_me'
          files = files.doc_or_attach_files.where('wiki_entries.creator_id = ?', current_user.id)
        when 'wiki'
          repos = @team.repos_by_user(current_user)
          files = files.join_wiki_infos.where('wiki_infos.repo_id IN (?)', repos.pluck(:id))
        when 'my_collection'
          node_ids = current_user.file_collections.where(team_id: @team.id).pluck(:node_id)
          files = @team.wiki_entries.where(id: node_ids)
        when 'attach_file'
          files = files.join_attach_files
          files = files.where('"wiki_entries".name like ?', "%#{params[:search]}%") if params[:search].present?
        when 'recycle'
          files = @team.wiki_entries
          files = files.where(parent_id: params[:directory]) if params[:directory].present?
          files = files.where(creator_id: current_user.id) if !can?(current_user, :global_read_doc, @team)
          files = files.only_deleted
          files = filter_by_recycle(files) if params[:directory].to_i.zero?
        end
      end

      files_sort_filter(files)
    end

    def tiles
      files = TeamPolicy::Scope.new(current_user, team).resolve_wiki_entries
      files = files.without_deleted
      case params[:scope].to_s.downcase
      when 'create_by_me'
        files = files.doc_or_attach_files.where('wiki_entries.creator_id = ?', current_user.id)
      when 'wiki'
        repo_ids = TeamPolicy::Scope.new(current_user, team).resolve_repo_ids
        files = files.join_wiki_infos.where('wiki_infos.repo_id IN (?)', repo_ids)
      when 'attach_file'
        files = files.join_attach_files
      else
        files = files.join_wiki_infos.where(wiki_infos: { repo_id: 0 })
      end
      files_sort_filter(filter_file_type(files, true))
    end

    def level(with_deleted: false)
      if params[:parent_id].present? && params[:parent_id].to_i > 0
        parent_node = @team.wiki_entries.find_by(id: params[:parent_id])
        return WikiEntry.none if parent_node.present? && !parent_node.has_read_auth?(current_user)
      end

      filter_keys = %w[name size updated_at created_at creator_id public]
      filter_values = %w[asc desc]
      files = @team.wiki_entries
      if with_deleted
        files = files.only_deleted
      else
        files = files.without_deleted
      end
      files = files.where(parent_id: params[:parent_id].to_i)
      files = files.join_directories if params[:scope] == 'directory'
      files = TeamPolicy::Scope.new(current_user, team).resolve_wiki_entries(files)
      files = filter_file_type(files)

      if params[:sort].present? && params[:direction].present? && filter_values.include?(params[:direction])
        if params[:sort] != 'size' && filter_keys.include?(params[:sort])
          files = files.order("wiki_entries.#{params[:sort]} #{params[:direction]}")
        end
      else
        files = files.order("\"wiki_entries\".is_top desc, \"wiki_entries\".sort desc, CASE WHEN \"wiki_entries\".entry_type = 'Folder' THEN 0 WHEN \"wiki_entries\".entry_type = 'WikiSpace' THEN 1 ELSE 2 END, \"wiki_entries\".name asc, \"wiki_entries\".updated_at desc")
      end
      files
    end

    def recycle_list
      files = @team.wiki_entries.only_deleted.order(deleted_at: :desc)
      files = files.where(parent_id: params[:parent_id]) if params[:parent_id].present?
      files = files.where(creator_id: current_user.id) unless can?(current_user, :global_read_doc, @team)
      files = filter_by_recycle(files) if params[:parent_id].to_i.zero?
      files = filter_file_type(files)
      files_sort_filter(files)
    end

    def update_file(wiki_entry)
      if !wiki_entry.attach_file? && @team.wiki_entries.where('BINARY name = ? AND file_type = ? AND parent_id = ?',
                                                               params[:name], wiki_entry.file_type, wiki_entry.parent_id).exists?
         raise DocFileError, 'A file with the same name already exists in this directory'

      end

      if wiki_entry.folder?
        wiki_entry.update(name: params[:name])
      elsif wiki_entry.attach_file? && params[:attach_file].present?
        wiki_entry = update_attach_file(wiki_entry)
      else
        file = wiki_entry.file
        raise DocFileError, 'A file with the same name already exists in this directory' unless wiki_entry.update(name: params[:name])

        file.update(name: params[:name])
      end

      wiki_entry
    rescue ActiveRecord::RecordNotUnique => e
      raise DocFileError, 'A file with the same name already exists in this directory'
    end

    def update_attach_file(wiki_entry)
      attach_file = wiki_entry.file
      update_params = params[:attach_file].slice(:name, :repo_id, :parent_id)
      parent_id = update_params.delete(:parent_id).to_i
      flag = wiki_entry.update(name: update_params[:name], parent_id:) rescue false
      raise DocFileError, 'A file with the same name already exists in this directory' unless flag

      attach_file.updated_by = current_user
      attach_file.update(update_params)
      attach_file.wiki_entry
    end

    def delete_attach_file(wiki_entry)
      attach_file = wiki_entry.file
      raise DocFileError, 'You do not have permission to write to the document' unless can?(current_user, :destroy, wiki_entry)

      attach_file.destroy
    end

    def delete_wiki_info(wiki_entry)
      wiki_info = wiki_entry.file
      raise DocFileError, 'Invalid File' if wiki_info.blank?

      raise DocFileError, 'You do not have permission to write to the document' unless can?(current_user, :destroy, wiki_entry)

      if wiki_info.repo_wiki?
        raise DocFileError, 'Please go to the repository page to delete the Wiki'

      end

      Doc::FileJob.perform_later('del', { wiki_info_id: wiki_info.id, user_id: current_user.id })
    end

    def delete_directory(wiki_entry)
      raise DocFileError, 'You do not have permission to delete this folder' unless can?(current_user, :destroy, wiki_entry)
      directory = wiki_entry.file
      directory.destroy if directory.present?
    end

    def breadcrumb_data(parent_id)
      breadcrumbs = []
      loop do
        wiki_entry = @team.wiki_entries.directories.find_by(id: parent_id)
        break if wiki_entry.blank?
        breadcrumbs << wiki_entry
        parent_id = wiki_entry.parent_id
        break if parent_id.zero?
      end

      breadcrumbs.reverse.collect do |breadcrumb|
        { id: breadcrumb.id, type: 'directory', name: breadcrumb.name }
      end
    end

    def recent_edit_list
      files = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries
      files = files.without_deleted
      files = files.where(sprint_id: params[:sprint_id].to_i) if params[:sprint_id].present?
      files = filter_file_type(files, true)
      wiki_info_ids = files.join_wiki_infos.select('wiki_infos.id').collect(&:id)
      wiki_sorts = @team.wiki_sorts
                            .where('editor_id = :user_id OR editing_user_id = :user_id', user_id: current_user.id)
                            .where('info_id IN (?)', wiki_info_ids)

      if params[:sort].present? && params[:direction].present? && %w[asc desc].include?(params[:direction]) && %w[name created_at updated_at].include?(params[:sort])
        wiki_sorts = wiki_sorts.order(params[:sort] => params[:direction].to_sym)
      else
        wiki_sorts = wiki_sorts.order('wiki_sorts.updated_at desc')
      end
      wiki_sorts
    end

    def recent_doc_list
      wiki_entries = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries
      wiki_entries = wiki_entries.wiki_infos
      wiki_entries = wiki_entries.without_deleted
      wiki_entries = wiki_entries.order('wiki_entries.updated_at desc')
      wiki_entries
    end

    def shared
      doc_ids = []
      doc_authorities = @team.doc_authorities

      access_level = [ ::DocAuthority::AUTH_READ, ::DocAuthority::AUTH_WRITE ]
      doc_ids += doc_authorities.where(target_type: 'User', target_id: current_user.id, access_level:).pluck(:node_id).uniq

      return WikiEntry.none if doc_ids.blank?

      wiki_entries = WikiEntry.where(id: doc_ids)
      wiki_entries = filter_file_type(wiki_entries)
      files_sort_filter(wiki_entries)

      if params[:search].present?
        wiki_entries = wiki_entries.where('name LIKE ?', "%#{params[:search]}%")
      end

      wiki_entries
    end

    def search_list
      sort = params[:sort] || 'updated_at'
      options = {
        team_id: @team.id,
        page: params[:page].to_i,
        sort: sort.to_s,
        order: 'desc',
        per: 40
      }

      unless can?(current_user, :global_read_doc, @team)
        files = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries
        options[:wiki_entry_ids] = files.pluck(:id)
      end

      unless can?(current_user, :global_read_repo, @team)
        ent_repo_ids = @team.repo_ids
        joined_repo_ids = current_user.repos.pluck(:id)
        not_joined_repo_ids = ent_repo_ids - joined_repo_ids
        wiki_info_ids = @team.wiki_infos.where(repo_id: not_joined_repo_ids).pluck(:id)
        not_joined_node_ids = @team.wiki_entries.wiki_infos.where(file_id: wiki_info_ids).pluck(:id)

        if not_joined_node_ids.present?
          if options[:wiki_entry_ids].blank?
            options[:wiki_entry_ids] = TeamPolicy::Scope.new(current_user, @team).resolve_wiki_entries.pluck(:id)
          end
          options[:wiki_entry_ids] = options[:wiki_entry_ids] - not_joined_node_ids
        end
      end
      options[:not_search_content] = true
      # res = Searches::Client.search_wiki_sorts(params[:search], options).records(includes: [wiki_info: :wiki_entry])
      # data = res.map_with_hit do |wiki_sort, hit|
      #   es_search_data(wiki_sort, hit)
      # end
      [ data.compact, res.count ]
    end

    private

    def filter_file_type(files, is_tile = false)
      if params[:file_type].present? && %w[WikiInfo Wiki DocDirectory AttachFile].include?(params[:file_type]) && params[:scope] != 'wiki'
        if params[:file_type].to_s == 'Wiki'
          query = %W[create_by_me attach_file].exclude?(params[:scope]) && is_tile ? 'wiki_infos.repo_id > 0' : 'repo_id > 0'
          files = files.where(query)
        else
          files = files.where(file_type: params[:file_type], repo_id: 0)
        end
      elsif %W[create_by_me attach_file].include?(params[:scope])
        files = files.where(repo_id: 0)
      end
      files
    end

    def filter_by_recycle(files)
      folder_fild_ids = files.select(&:folder?).collect(&:id)
      file_ids = files.select { |file| !folder_fild_ids.include?(file.parent_id) }.collect(&:id)
      files.where(id: folder_fild_ids + file_ids)
    end

    def files_sort_filter(files)
      filter_keys = %w[name size updated_at created_at creator_id public]
      filter_values = %w[asc desc]
      files = files.where(sprint_id: params[:sprint_id].to_i) if params[:sprint_id].present?
      if params[:filter].present? && params[:filter][:name].present? && filter_values.include?(params[:filter][:type])
        if params[:filter][:name] == 'size'
          files = files.order("size #{params[:filter][:type]}")
        elsif filter_keys.include?(params[:filter][:name])
          files = files.order("wiki_entries.#{params[:filter][:name]} #{params[:filter][:type]}")
        end
      elsif params[:sort].present? && params[:direction].present? && filter_values.include?(params[:direction])
        if params[:sort] != 'size' && filter_keys.include?(params[:sort])
          files = files.order("wiki_entries.#{params[:sort]} #{params[:direction]}")
        end
      else
        if params[:scope] == 'root' || params[:scope] == 'recycle' || params[:scope] == 'project'
          files = files.order("\"wiki_entries\".is_top desc, CASE WHEN \"wiki_entries\".entry_type = 'Folder' THEN 0 WHEN \"wiki_entries\".entry_type = 'WikiSpace' THEN 1 ELSE 2 END, \"wiki_entries\".name asc, \"wiki_entries\".updated_at desc")
        else
          files = files.order('"wiki_entries".is_top desc, "wiki_entries".updated_at desc')
        end
      end
      files
    end
  end
end
