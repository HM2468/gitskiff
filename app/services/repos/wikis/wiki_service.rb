# frozen_string_literal: true

module Repos
  module Wikis
    class WikiService < BaseService
      include MarkupHelper

      def create
        raise ValidationError, 'Invalid document repository' if gollum_wiki.nil?
        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        # A repo wiki is a flat list of pages — no folders, no nesting. Force
        # this regardless of what a caller (e.g. an API client) passes; only
        # a team KB space is allowed a real hierarchy.
        parent_id = wiki_space.repo_wiki? ? 0 : params[:parent_id].to_i
        type      = wiki_space.repo_wiki? ? 'file' : params[:type].to_s

        Validator.check!(:create, params.merge(parent_id:, type:))

        parent_path = nil
        if parent_id > 0
          parent_node = WikiNode.find(parent_id)
          parent_path = File.join(parent_node.parent_path, parent_node.name)
        end

        action     = type == 'folder' ? 'create_folder' : 'create_file'
        extname    = '.md'
        content    = params[:content].presence
        message    = params.dig(:wiki, :message).presence

        wiki_page = ActionService.call(action, current_user, wiki_space, {
          title: params[:title], parent: parent_path, extname:, content:, message:
        })

        max_order = wiki_space.wiki_nodes.where(parent_id:).maximum(:sort_order).to_i
        wiki_node = wiki_space.wiki_nodes.create!(
          name:            wiki_page.title,
          parent_id:,
          sort_order:      max_order + 1,
          team_id:         @team&.id.to_i,
          editor_id:       current_user.id,
          creator_id:      current_user.id,
          node_type:       'unknown',
          last_updated_at: Time.current
        )
        wiki_node.sync_path_from!(wiki_page)
        bump_wiki_space_timestamp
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

        Validator.check!(:update, title: new_title)

        last_time = Time.zone.parse(wiki[:last_edit_time]) rescue nil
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

        wiki_node.sync_path_from!(wiki_page)
        wiki_node.update!(editor_id: current_user.id, last_updated_at: Time.current)
        bump_wiki_space_timestamp
        wiki_node
      end

      def delete
        raise ValidationError, 'You do not have permission to write to the document' unless wiki_space&.can?(:write, current_user)

        wiki_node = get_node_by_id(params[:sort_id])
        raise ValidationError, 'File has been changed, please refresh to get the latest content' if wiki_node.blank?

        # node_type on the record is authoritative — no view currently sends
        # params[:is_file], so relying on it here always fell through to delete_dir.
        is_file = wiki_node.file?

        # git_path is the only trusted source for where this node lives in the
        # repo — it's kept in sync on every create/update via sync_path_from!.
        # No fallback reconstruction here: a blank git_path means the record is
        # broken and should fail loudly rather than guess a path that may not exist.
        file_path = wiki_node.git_path

        if is_file
          gollum_wiki.delete_file(current_user, file_path)
        else
          gollum_wiki.delete_dir(current_user, file_path)
        end

        delete_ids = collect_node_ids(wiki_node)
        if wiki_space.wiki_nodes.where(id: delete_ids).delete_all
          bump_wiki_space_timestamp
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
        rendered       = wiki_page ? markup(wiki_page.filename, wiki_page.content, pipeline: :wiki) : ''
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

        rendered   = markup(wiki_page.filename, wiki_page.content, pipeline: :wiki)
        raw_commit = wiki_space.wiki.repository.commit(sha)
        commit     = Commit.new(raw_commit) if raw_commit
        { rendered:, commit: }
      end

      def redis_key(with_content = false)
        [ 'list_server_', wiki_space.id, with_content, wiki_space.last_updated_at.to_f ].join('@')
      end

      private

      def collect_node_ids(wiki_node)
        ids = [ wiki_node.id ]
        wiki_space.wiki_nodes.where(parent_id: wiki_node.id).each do |child|
          ids.concat(collect_node_ids(child))
        end
        ids
      end

      def get_extname(wiki_node)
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
            wiki_node.update(extname:)
            return extname
          end
        end

        Gitskiff::WikiPage::EXTNAME
      end

      def bump_wiki_space_timestamp
        wiki_space.update!(last_updated_at: Time.current)
      end
    end
  end
end
