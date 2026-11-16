# frozen_string_literal: true

module KnowledgeBases
  # Manages team KB wiki space lifecycle: create, delete, import from zip.
  # Corresponds to old Wikis::DocsService (team KB paths only).
  class SpaceService < BaseService
    require 'zip'

    def create_space
      doc = params[:doc]
      return error 'Parameter error, please refresh the page and try again' if doc.blank?

      wiki_space = create_space!(name: doc[:name], parent_id: doc[:directory_id])
      { code: 200, msg: 'Document created successfully', data: wiki_space }
    rescue => ex
      error(ex.message)
    end

    # Creates a document under parent_id (0 = root) => WikiSpace. Raises
    # PermissionError / DocFileError.
    def create_space!(name:, parent_id:)
      parent_id = parent_id.to_i
      ensure_write_on_parent!(parent_id)
      raise DocFileError, 'Document name cannot be blank' if name.blank?

      if @team.wiki_entries.without_deleted.spaces.where(name:, parent_id:).exists?
        raise DocFileError, 'A file with the same name already exists in this directory'
      end

      wiki_space = nil
      ActiveRecord::Base.transaction do
        wiki_space = WikiSpace.init_for_team_kb(
          @team, name:, path: WikiEntry.generate_path(name, @team),
          creator: current_user, parent_id:
        )
        raise ActiveRecord::Rollback, 'Space creation failed' if wiki_space.nil?
      end
      raise DocFileError, 'Space creation failed' if wiki_space.nil?

      begin
        wiki_space.create_doc
      rescue => ex
        wiki_space.destroy
        Gitskiff::AppLogger.info "KnowledgeBases::SpaceService#create_space! init repo fail: #{ex.message}"
        raise DocFileError, 'Document initialization failed'
      end

      record_activity(wiki_space.reload.wiki_entry, OperateLogs::ActionCode::KB_DOC_CREATE)
      wiki_space
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      raise DocFileError, 'A file with the same name already exists in this directory'
    end

    def delete_space(wiki_space)
      unless wiki_space.wiki_entry&.can_write?(current_user) || can?(current_user, :global_destroy_wiki, @team)
        raise ValidationError, 'You do not have permission to delete this document'
      end

      wiki_entry = wiki_space.wiki_entry
      raise ValidationError, 'You do not have permission to delete this document' if wiki_entry.blank?

      wiki_entry.move_to_recycle
      record_activity(wiki_entry, OperateLogs::ActionCode::KB_DOC_MOVE_TO_TRASH)
    end

    def create_from_import
      tmp_path  = params[:file_path]
      parent_id = params[:parent_id]

      all_actions = zip_to_actions(tmp_path)
      return [ '1. Invalid format. 2. For non-text files use Upload Attachment.' ] if all_actions.blank?

      doc_actions    = actions_with_doc_path(all_actions)
      error_messages = doc_actions.delete(:messages)

      doc_actions.each do |doc_path, hash|
        actions  = hash[:actions]
        doc_name = hash[:doc_name]
        dir_name = hash[:dir_name]

        if actions.empty?
          error_messages << "#{doc_path} import failed: Document is empty"
          next
        end
        if doc_name.nil?
          error_messages << 'Document name is empty'
          next
        end
        if @team.wiki_spaces.exists?(path: doc_path)
          error_messages << "#{doc_path} import failed: path is already occupied"
          next
        end

        wiki_space = nil
        entry_parent_id = parent_id
        ActiveRecord::Base.transaction do
          entry_parent_id = create_directory_by_import(dir_name) if dir_name.present?
          wiki_space = WikiSpace.init_for_team_kb(
            @team, name: doc_name, path: doc_path,
            creator: current_user, parent_id: entry_parent_id.to_i
          )
        end

        wiki = wiki_space.wiki
        wiki.create_repository
        unless wiki.exists?
          wiki_space.destroy
          error_messages << "Failed to import #{doc_path}: Unable to initialize document repository"
          next
        end

        begin
          wiki.multi_action(current_user, message: 'upload file from team', actions:)
        rescue => ex
          error_messages << "#{doc_path} import failed: #{ex.message}"
        end
      end

      if params[:sync]
        result = {
          status:        200,
          error_messages:,
          error_count:   error_messages.size,
          success_count: doc_actions.size - error_messages.size
        }
        Rails.cache.write(import_redis_key, result.to_json, expires_in: 1.day)
      else
        error_messages
      end
    end

    def create_sample_space(target = 'Team', extra = {})
      path = params[:path].presence || WikiEntry.generate_path(params[:name], @team)

      wiki_space = WikiSpace.init_for_team_kb(
        @team, name: params[:name], path:,
        creator: current_user, parent_id: params[:parent_id].to_i
      )

      options = sample_options(target, extra)
      wiki_space.wiki.init_sample_repo(current_user, options)
      wiki_space
    end

    def import_redis_key
      "@import-zip-to-kb-#{@team.id}@"
    end

    private

    def create_directory_by_import(directory_name)
      existing = @team.wiki_entries.folders.find_by(name: directory_name, parent_id: params[:parent_id].to_i)
      return existing.id if existing.present?

      entry = @team.wiki_entries.create!(
        name:       directory_name,
        entry_type: 'Folder',
        target_id:  0,
        parent_id:  params[:parent_id].to_i,
        creator_id: current_user.id
      )
      entry.id
    end

    def actions_with_doc_path(actions)
      result             = { messages: [] }
      first_root_name    = nil

      actions.each do |action|
        original_path               = action[:file_path]
        root_name, customize_path, file_path = original_path.split('/', 3)
        next if root_name.blank? || customize_path.blank? || file_path.blank?
        first_root_name ||= root_name
        next if first_root_name != root_name

        doc_name, doc_path, dir_name = customize_path.split('|')
        doc_name = doc_name.gsub(/_(\d)+\.(\d)+(_(\d)+)?$/, '')
        doc_path = ([ *'a'..'z' ]).sample(8).join if doc_path.blank?

        if doc_name.blank?
          result[:messages] << "#{original_path} import failed: document name is empty"
          next
        end

        action[:file_path] = file_path
        result[doc_path] ||= { doc_name:, dir_name:, actions: [] }
        result[doc_path][:actions] << action
      end

      result
    end

    def sample_options(target, extra = {})
      case target
      when 'Team'
        { title: 'Grasp Gitskiff Knowledge Base in just 3 minutes.md',
          source: 'public/team_tickets/wiki.md' }
      when 'SprintDaily'
        date = (extra[:date].presence || Time.current).to_fs(:date)
        { title: "#{date}.md",
          content: "Yesterday's completed tickets: --- Today's planned tickets: --- Risks and assistance needed: " }
      when 'SprintSummary'
        { title: 'Home.md',
          content: 'Good points of this iteration: --- The following shortcomings still exist in this iteration: --- Optimization plan for the shortcomings: ' }
      else
        {}
      end
    end

    def zip_to_actions(zip_path)
      actions        = []
      num_files      = 0
      free_file_size = 200 * 1024**2

      Zip::File.open(zip_path) do |zip_file|
        zip_file.each do |entry|
          next unless entry.ftype == :file && entry.name_safe?
          next unless (free_file_size - entry.size) > 0 && num_files < 1000

          content = entry.get_input_stream.read
          next if Gitskiff::EncodingHelper.instance_method(:detect_binary?).bind(self).call(content) rescue false

          content   = '.keep' if content.empty?
          file_path = entry.name.downcase.end_with?(*%w[.mdown .md .mkdn .mdwn .markdown]) ?
            entry.name : "#{entry.name}.md"
          num_files      += 1
          free_file_size -= entry.size
          actions << { action: :create, file_path:, content: }
        end
      end
      actions
    end
  end
end
