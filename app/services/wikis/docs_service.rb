# encoding: utf-8

module Wikis
  class DocsService < BaseService
    require 'zip'
    def initialize(team, current_user, params)
      @team, @current_user, @params = team, current_user, params.with_indifferent_access
    end

    def create_doc
      doc = params[:doc]
      return error 'Parameter error, please refresh the page and try again' if doc.blank?

      doc[:path] = TranslationService.translate(doc[:name])
      directory_id = doc[:directory_id].to_i
      project_id = doc[:project_id].to_i
      unless directory_id.zero?
        parent_node = team.doc_nodes.find_by(id: directory_id)
        project_id = parent_node&.project_id
      end

      unless can?(current_user, :global_create_doc, @team)
        unless directory_id.zero?
          directory_node = @team.doc_nodes.find_by_id(directory_id)
          unless directory_node.present? && directory_node.can_write?(current_user)
            return error 'You do not have permission to write to the document'

          end
        end
      end

      doc[:path] = DocNode.generate_path(doc[:name], @team)

      doc_params = doc.slice(:path, :name, :description)
      doc_params[:creator_id] = current_user.id
      doc_params[:project_id] = project_id
      wiki_info = @team.wiki_infos.new(doc_params)

      ActiveRecord::Base.transaction do
        wiki_info.save!
        doc_node = team.doc_nodes.create!(
          name: wiki_info.name,
          file_type: wiki_info.class.name,
          file_id: wiki_info.id,
          parent_id: doc[:directory_id].to_i,
          project_id:,
          public: project_id > 0 ? DocNode::PRIVATE : doc[:auth].to_i,
          creator_id: wiki_info.creator_id
        )

        if project_id > 0
          project = @team.projects.find_by_id(project_id)
          doc_node.related_access_to(project, doc[:auth].to_i)
        end
      end

      begin
        wiki_info.remove_wiki
        wiki_info.create_doc
      rescue => ex
        wiki_info.destroy
        Gitskiff::AppLogger.info "Init Wiki Repo Fail, path: #{wiki_info.path_with_namespace} Error: #{ex.message}"
        return error 'Document initialization failed'

      end

      { code: 200, msg: 'Document created successfully', redirect_url: redirect_url_after_create(wiki_info), data: file_item_data(current_user, wiki_info.doc_node) }

    rescue => ex
      error(ex.message)
    end

    def create_from_team
      tmp_path = params[:file_path]
      parent_id = params[:parent_id]

      all_actions = zip_to_actions(tmp_path)
      return [ "#{'1. Invalid format, please refer to the example file. 2. If uploading a non-text format, please use the \'Upload Attachment\' function.'}" ] if all_actions.blank?

      doc_actions = actions_with_doc_path(all_actions)
      error_messages = doc_actions.delete(:messages)

      doc_actions.each do |doc_path, hash|
        actions = hash[:actions]
        doc_name = hash[:doc_name]
        dir_name = hash[:dir_name]

        next (error_messages << "#{('%{doc_path} import failed: Document is empty' % { doc_path: })}") if actions.empty?
        next (error_messages << 'Document name is empty') if doc_name.nil?

        next (error_messages << "#{('%{doc_path} import failed: %{doc_path} is already occupied' % { doc_path: })}") if @team.wiki_infos.exists?(path: doc_path)

        ActiveRecord::Base.transaction do
          wiki_info = WikiInfo.create!(name: doc_name, path: doc_path, creator_id: current_user.id, team_id: team.id)
          parent_id = create_directory_by_import(dir_name) if dir_name.present?
          wiki_info.create_doc_node!(parent_id: parent_id.to_i, project_id: params[:project_id].to_i)
        end

        wiki = wiki_info.wiki
        wiki.create_repository
        unless wiki.exists?
          wiki_info.destroy
          next (error_messages << "#{('Failed to import %{doc_path}: Unable to initialize document repository' % { doc_path: })}")
        end

        begin
          wiki.multi_action(current_user, message: 'upload file from team', actions:)
        rescue Wiki::CouldNotCreateWikiError => ex
          error_messages << "#{('%{doc_path} imported failed %{ex_message}' % { doc_path:, ex_message: ex.message })}"
        rescue => ex
          Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{ex.message}\n#{ex.backtrace.join("\n")}"
          error_messages << "#{('%{doc_path} import failed: failed to create document' % { doc_path: })}"
        end
      end

      if !!params[:sync]
        result = {
          status: 200,
          error_messages:,
          error_count: error_messages.size,
          success_count: doc_actions.size - error_messages.size
        }

        Rails.cache.write(import_redis_key, result.to_json, expires_in: 1.day)
      else
        error_messages
      end
    end

    def import_redis_key
      "@import-zip-to-doc-#{team.id}@"
    end

    def delete_doc(wiki_info)
      unless wiki_info.is_creator?(current_user) || can?(current_user, :global_destroy_doc, @team)
        raise ValidationError, 'You do not have permission to delete this document'
      end

      raise ValidationError, 'Please go to the repository Wiki page to delete' if wiki_info.repo_wiki?

      doc_node = wiki_info.doc_node
      raise ValidationError, 'You do not have permission to delete this document' if doc_node.blank?

      doc_node.move_to_recycle
    end

    def create_sample_doc(target = 'Team', extra = {})
      project_id = params[:project_id].to_i
      wiki_info = @team.wiki_infos.new(params.slice(:path, :name, :project_id, :creator_id))

      ActiveRecord::Base.transaction do
        wiki_info.save!
        doc_node = team.doc_nodes.create!(
          name: wiki_info.name,
          file_type: wiki_info.class.name,
          file_id: wiki_info.id,
          project_id:,
          public: project_id > 0 ? DocNode::PRIVATE : params[:auth].to_i,
          creator_id: wiki_info.creator_id,
          parent_id: params[:parent_id].to_i,
          scrum_sprint_id: params[:scrum_sprint_id].to_i,
        )
        if project_id > 0
          project = @team.projects.find_by_id(project_id)
          doc_node.related_access_to(project, params[:auth].to_i)
        end
      end

      options = sample_options(target, extra)
      wiki_info.remove_wiki
      wiki_info.wiki.init_sample_repo(current_user, options)
    end

    def create_sprint_demo_doc
      project_id = params[:project_id].to_i
      wiki_info = @team.wiki_infos.new(params.slice(:path, :name, :project_id, :creator_id))

      doc_node = nil
      ActiveRecord::Base.transaction do
        wiki_info.save!
        doc_node = team.doc_nodes.create!(
          name: wiki_info.name,
          file_type: wiki_info.class.name,
          file_id: wiki_info.id,
          project_id:,
          public: project_id > 0 ? DocNode::PRIVATE : params[:auth].to_i,
          creator_id: wiki_info.creator_id,
          parent_id: params[:parent_id].to_i,
          scrum_sprint_id: params[:scrum_sprint_id].to_i,
          )
        if project_id > 0
          project = @team.projects.find_by_id(project_id)
          doc_node.related_access_to(project, params[:auth].to_i)
        end
      end

      options = sprint_doc_demo_options(params[:name])
      wiki_info.remove_wiki
      wiki_info.wiki.init_demo_repo(current_user, options)
      doc_node
    end

    private

    def redirect_url_after_create(wiki_info)
      ProUrl.wiki(wiki_info, team: @team)
    end

    def create_directory_by_import(directory_name)
      directories = @team.doc_nodes.directories.where(name: directory_name, parent_id: params[:parent_id].to_i)
      if directories.exists?
        parent_id = directories.first.id
      else
        direcotry = @team.doc_directories.create
        create_params = {
          name: directory_name,
          file_type: direcotry.class.name,
          file_id: direcotry.id,
          parent_id: params[:parent_id].to_i
        }
        doc_node = @team.doc_nodes.create(create_params)
        parent_id = doc_node.id if doc_node.present?
      end
      parent_id
    end

    #   root_name/doc_name/file_path...
    #   root_name/doc_name|doc_path|dir_name/file_path...
    def actions_with_doc_path(actions)
      result = {}
      result[:messages] = []
      first_root_name = nil

      actions.each do |action|
        original_path = action[:file_path]

        root_name, customize_path, file_path = original_path.split('/', 3)
        next if root_name.blank? || customize_path.blank? || file_path.blank?
        next if (first_root_name ||= root_name) && first_root_name != root_name

        doc_name, doc_path, dir_name = customize_path.split('|')
        doc_name = doc_name.gsub(/_(\d)+.(\d)+(_(\d)+)?$/, '')
        doc_path = ([ *?A..?Z ]+[ *?a..?z ]).sample(8).join if doc_path.blank?

        next result[:messages] << "#{('%{original_path} import failed: document name is empty' % { original_path: })}" if doc_name.blank?

        action[:file_path] = file_path

        result[doc_path] ||= {}
        result[doc_path][:doc_name] ||= doc_name
        result[doc_path][:dir_name] ||= dir_name
        result[doc_path][:actions] ||= []
        result[doc_path][:actions] << action
      end

      result
    end

    def sample_options(target, extra = {})
      extname = '.md'
      options = {}
      case target
      when 'Team'
        options = {
          title: "#{('Grasp Gitskiff Pro Document Hub %{extname} in just 3 minutes' % { extname: })}",
          source: "public/team_tickets/wiki#{extname}"
        }
      when 'ScrumSprintDaily'
        date = (extra[:date].presence || Time.now).to_s(:date)
        options = {
          title: "#{date}#{extname}",
          content: "#{'Yesterday\'\'s completed tickets: --- Today\'\'s planned tickets: --- Risks and assistance needed: '}"
        }
      when 'ScrumSprintSummary'
        options = {
          title: "Home#{extname}",
          content: 'Good points of this iteration: --- The following shortcomings still exist in this iteration: --- Optimization plan for the shortcomings: '
        }
      end
      options
    end

    def sprint_doc_demo_options(target)
      extname = '.md'
      options = {}
      case target
      when 'Multi-person ordering PRD'
        options = {
          title: "#{('Multi-person ordering PRD (example) %{extname}' % { extname: })}",
          source: "public/team_tickets/sprint1_demo_doc#{extname}"
        }
      when 'Self-service invoicing PRD'
        options = {
          title: "#{('Multi-person ordering PRD (example) %{extname}' % { extname: })}",
          source: "public/team_tickets/sprint2_demo_doc#{extname}"
        }
      end
      options
    end
  end
end
