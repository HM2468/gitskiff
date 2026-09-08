# frozen_string_literal: true

module Repos
  module Wikis
    class WikiService < BaseService
      include MarkupHelper

      def get_wiki
        raise ValidationError, 'You do not have permission to read this document' unless wiki_space&.can?(:read, current_user)

        params[:version_id] ||= 'master'
        ActionService.call(:search, current_user, wiki_space, params)
      end

      def create
        raise ValidationError, 'Invalid document repository' if gollum_wiki.nil?
        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        Validator.check!(:create, params)

        parent_path = nil
        if params[:parent_id].to_i > 0
          parent_node = WikiNode.find(params[:parent_id])
          parent_path = File.join(parent_node.parent_path, parent_node.name)
        end

        action     = params[:type].to_s == 'folder' ? 'create_folder' : 'create_file'
        extname    = '.md'
        content    = params[:content].presence
        message    = params.dig(:wiki, :message).presence

        wiki_page = ActionService.call(action, current_user, wiki_space, {
          title: params[:title], parent: parent_path, extname:, content:, message:
        })

        max_order = wiki_space.wiki_nodes.where(parent_id: params[:parent_id].to_i).maximum(:sort_order).to_i
        wiki_node = wiki_space.wiki_nodes.create!(
          name:            wiki_page.title,
          parent_id:       params[:parent_id].to_i,
          sort_order:      max_order + 1,
          team_id:         @team&.id.to_i,
          editor_id:       current_user.id,
          creator_id:      current_user.id,
          node_type:       'file',
          last_updated_at: Time.now,
          extname:         wiki_page.extname.presence,
          git_path:        wiki_page.path
        )
        [ wiki_node, wiki_page ]
      end

      def update
        wiki  = params[:wiki]
        raise ValidationError, 'Parameter Error' if wiki.nil?
        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        wiki_node = get_node_by_id(wiki[:sort_id])
        raise ValidationError, 'File has been deleted, please refresh and try again' if wiki_node.blank?

        new_title = wiki[:new_title].strip_emoji
        content   = wiki[:content].blank? ? CREATE_TOKEN : wiki[:content]
        mentioned_user_ids = wiki[:mentioned_user_ids].to_s.split(',')

        Validator.check!(:update, title: new_title)

        last_time = Time.parse(wiki[:last_edit_time]) rescue nil
        if wiki[:force].to_i.zero? && last_time.present? &&
           wiki_node.last_updated_at.to_i != last_time.to_i && content != wiki_node.content
          raise ConflictError, 'There was a conflict in the document during commit'
        end

        repo_payload = {
          sort_id:        wiki_node.id,
          old_title:      wiki_node.name,
          new_title:,
          new_content:    content,
          commit_message: wiki[:message],
          extname:        params[:extname] || get_extname(wiki_node)
        }
        wiki_page = ActionService.call(:update, current_user, wiki_space, repo_payload)

        team = wiki_node.team
        valid_mentioned_user_ids = team.present? ? team.all_users.where(id: mentioned_user_ids).pluck(:id) : []

        wiki_node.update!(
          name:              new_title,
          git_path:          wiki_page.path,
          editing_user_id:   nil,
          editor_id:         current_user.id,
          node_type:         'file',
          last_updated_at:   Time.now,
          mentioned_user_ids: valid_mentioned_user_ids
        )
        wiki_node
      end

      def rename
        wiki_node = get_node_by_id(params[:sort_id].to_i)
        raise ValidationError, 'Invalid File' if wiki_node.blank?
        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        if params[:new_title].blank? || params[:new_title].include?('/') || params[:new_title].length > 64
          raise ValidationError, 'Title is empty or contains /, please enter again'
        end

        new_title   = params[:new_title]
        parent_path = wiki_node.parent_path
        old_path    = Pathname.new(parent_path).join(wiki_node.title).to_s
        new_path    = Pathname.new(parent_path).join(new_title).to_s.strip_emoji

        gollum_wiki.move_dir(current_user, new_path, old_path)
        wiki_node.update!(name: new_title, git_path: new_path)
        wiki_node
      end

      def drag
        old_path       = params[:old_path]
        new_path       = params[:new_path]
        node_id        = params[:sort_id]
        parent_node_id = params[:parent_sort_id].to_i

        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        wiki_node = get_node_by_id(node_id)
        return error 'Invalid node, please refresh and try again' if wiki_node.blank?

        if wiki_node.parent_id == parent_node_id
          sorts = wiki_space.wiki_nodes.where(parent_id: wiki_node.parent_id).order(:sort_order)
          if params[:prev_id].blank? || params[:prev_id].to_i == 0
            wiki_node.update_attribute(:sort_order, sorts.first.sort_order.to_i - 1)
          else
            sort_ids = sorts.pluck(:id).reject { |id| id == wiki_node.id }
            up_index = sort_ids.find_index { |s| s == params[:prev_id].to_i }
            sort_ids.insert(up_index.to_i + 1, wiki_node.id)
            update_sort_order(sort_ids.compact, wiki_node, nil)
          end
        else
          if params[:is_file].to_i == 1
            old_path += (params[:extname].presence || get_extname(wiki_node))
            new_path += (params[:extname].presence || get_extname(wiki_node))
            gollum_wiki.move_file(current_user, new_path, old_path)
            wiki_node.update(git_path: new_path)
          else
            gollum_wiki.move_dir(current_user, new_path, old_path)
          end

          sort_ids = wiki_space.wiki_nodes.where(parent_id: parent_node_id).order(:sort_order).pluck(:id)
          if params[:prev_id].present?
            up_index = sort_ids.find_index { |s| s == params[:prev_id].to_i }
            sort_ids.insert(up_index.to_i + 1, wiki_node.id)
          else
            sort_ids.insert(0, wiki_node.id)
          end
          update_sort_order(sort_ids.compact, wiki_node, parent_node_id)
        end
        wiki_node.reload
      end

      def remark_edit
        wiki_node = get_node_by_id(params[:sort_id])
        wiki_node&.update(editing_user_id: current_user.id)
        { code: 200, msg: 'success' }
      end

      def delete
        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        wiki_node = get_node_by_id(params[:sort_id])
        raise ValidationError, 'File has been changed, please refresh to get the latest content' if wiki_node.blank?

        file_path = Pathname.new(wiki_node.parent_path).join(wiki_node.name).to_s

        if params[:is_file].to_i == 1
          file_path += (params[:extname].presence || get_extname(wiki_node, :delete))
          gollum_wiki.delete_file(current_user, file_path)
        else
          gollum_wiki.delete_dir(current_user, file_path)
        end

        delete_ids = collect_node_ids(wiki_node)
        if wiki_space.wiki_nodes.where(id: delete_ids).delete_all
          wiki_space.update_column(:last_updated_at, Time.now)
        end
      end

      def history(options)
        wiki_node = get_node_by_id(params[:sort_id])
        raise ValidationError, 'Invalid file -1' unless wiki_node

        wiki_page = find_page(wiki_node.title, wiki_node.parent_path)
        raise ValidationError, 'Invalid file -2' if wiki_page.nil?
        raise ValidationError, 'Cannot find the history record' if wiki_page.versions.blank?

        params[:extname] = wiki_node.extname.presence || '.md'
        file_path = wiki_node.git_path
        commits = wiki_page.versions(options).select do |commit|
          find_page_by_path(file_path, commit.id).present?
        end
        total_count = wiki_page.commit_total(options)
        [ commits, total_count ]
      end

      def update_access
        wiki_node = wiki_space.wiki_nodes.find_by(id: params[:sort_id])
        return error('Invalid File') if wiki_node.blank?
        wiki_node.update_attribute(:status, params[:access_level])
        { code: 200, msg: 'Update successful' }
      end

      def show_page
        return unless wiki_space&.can?(:read, current_user) || wiki_space&.all_public?

        node_id    = @params[:sort_id]
        wiki_title = @params[:wiki_title]
        parent     = @params[:parent]

        if node_id.present? && (wiki_node = get_node_by_id(node_id)).present?
          wiki_title = wiki_node.name
          parent     = wiki_node.parent_path
        end

        wiki_page = find_page(wiki_title, parent)
        wiki_node&.update(git_path: wiki_page.path) if wiki_page.present?
        wiki_page
      end

      def commit
        return @commit if @commit.present?
        if gollum_wiki.present? && gollum_wiki.exists? && gollum_wiki.commit.present?
          @commit = gollum_wiki.commit.short_id
        end
      end

      # Returns { rendered:, revision_count: } for the page view.
      def page_result(wiki_node, version_id: nil)
        wiki_page = wiki_space.wiki.get_wiki_page(
          wiki_node.git_path,
          sha:  version_id.presence || Gitskiff::Wiki::BRANCH,
          type: wiki_node.file? ? :blob : :tree
        )
        rendered       = wiki_page ? markup(wiki_page.filename, wiki_page.content, pipeline: :wiki, commonmarker_opts: [ :HARDBREAKS ]) : ''
        revision_count = wiki_page ? wiki_page.versions(limit: 1000, offset: 0).size : 0
        { rendered:, revision_count: }
      end

      # Returns { commits:, total_count:, total_pages: } for the history view.
      def history_result(wiki_node, page_num: 1, per_page: 25)
        options   = { limit: per_page, offset: (page_num - 1) * per_page }
        wiki_page = wiki_space.wiki.get_wiki_page(
          wiki_node.git_path,
          sha:  Gitskiff::Wiki::BRANCH,
          type: wiki_node.file? ? :blob : :tree
        )
        return { commits: [], total_count: 0, total_pages: 0 } if wiki_page.nil?

        commits     = wiki_page.versions(options)
        total_count = wiki_page.commit_total(options)
        total_pages = (total_count.to_f / per_page).ceil
        { commits:, total_count:, total_pages: }
      end

      # Returns { rendered:, commit: } for a specific historical version.
      # Raises ValidationError if the version is not found.
      def version_result(wiki_node, sha)
        extname   = wiki_node.extname.presence || Gitskiff::WikiPage::EXTNAME
        wiki_page = find_page(wiki_node.title, wiki_node.parent_path, sha)
        raise ValidationError, I18n.t('wikis.history.version_not_found') if wiki_page.nil?

        rendered   = markup(wiki_page.filename, wiki_page.content, pipeline: :wiki, commonmarker_opts: [ :HARDBREAKS ])
        raw_commit = wiki_space.wiki.repository.commit(sha)
        commit     = Commit.new(raw_commit) if raw_commit
        { rendered:, commit: }
      end

      def redis_key(with_content = false)
        [ 'list_server_', forbidden_nodes.join(':'), wiki_space.id, with_content, wiki_space.last_updated_at.to_i ].join('@')
      end

      private

      def forbidden_nodes
        return @forbidden_nodes unless @forbidden_nodes.nil?
        if current_user.present? && @repo.present? && !@repo.visibility_public?
          @forbidden_nodes = wiki_space.wiki_nodes.reject { |n| can_access_node?(n) }.map(&:id)
        end
        @forbidden_nodes || []
      end

      def can_access_node?(node)
        return true if node.access_public?
        return can?(current_user, :admin_wiki, @repo) if node.access_admin_restricted?
        return can?(current_user, :write_wiki, @repo) if node.access_write_restricted?
        can?(current_user, :read_wiki, @repo)
      end

      def update_sort_order(sort_ids, wiki_node, parent_id = nil)
        id_order_hash = sort_ids.each_with_index.to_h
        wiki_space.wiki_nodes.where(id: sort_ids).each do |node|
          update_params = { sort_order: id_order_hash[node.id] }
          if parent_id && node.id == wiki_node.id && parent_id != node.parent_id
            update_params[:parent_id] = parent_id
          end
          node.update(update_params)
        end
      end

      def collect_node_ids(wiki_node)
        ids = [ wiki_node.id ]
        wiki_space.wiki_nodes.where(parent_id: wiki_node.id).each do |child|
          ids.concat(collect_node_ids(child))
        end
        ids
      end

      def get_extname(wiki_node, action = nil)
        return wiki_node.extname if wiki_node.extname.present?

        space = wiki_node.wiki_space
        return unless space.present?

        filenames = if wiki_node.parent_path.blank?
          space.wiki.tree('master').entries.map(&:name)
                    else
          space.wiki.tree('master', wiki_node.parent_path).entries.map(&:name)
                    end

        filenames.each do |filename|
          if wiki_node.name == filename.split('.')[0]
            extname = File.extname(filename)
            wiki_node.update(extname:) unless action == :delete
            return extname
          end
        end

        Gitskiff::WikiPage::EXTNAME
      end
    end
  end
end
