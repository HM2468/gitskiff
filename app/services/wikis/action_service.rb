# encoding: utf-8

# ActionService
module Wikis
  class ActionService < ::Wikis::BaseService
    # Usage Example
    # Wikis::ActionService.call(:update, payload)
    #
    # The payload format:
    # When action: update
    #   payload: { sort_id: 1, old_title: 'test', old_parent: 'topic', commit_message: 'CommitMessage' }
    # When action: create_file || create_folder
    #   payload: { title: 'test', parent: 'topic'}
    # When ...
    def self.call(action, user, wiki_info, payload)
      srv = new(nil, user, wiki_info, payload)
      case action.to_s
      when 'search'
        srv.search(payload[:sort_id], payload[:version_id])
      when 'update'
        srv.update(payload[:sort_id], payload[:old_title], payload[:new_title], payload[:new_content], payload[:commit_message])
      when 'create_file'
        srv.create_file(payload[:title], format_file_path(payload[:parent]), content: payload[:content])
      when 'create_folder'
        srv.create_folder(payload[:title], format_file_path(payload[:parent]))
      end
    end

    def search(sort_id, version_id)
      wiki_sort = get_sorts_by_id(sort_id)
      parent_path = params[:parent].to_s
      wiki_title = params[:wiki_title].to_s

      if version_id != 'master' || wiki_sort.try(:wiki_data).blank? || wiki_sort.try(:version).nil?
        title = wiki_sort.try(:title) || wiki_title
        parent = wiki_sort.try(:parent_path) || parent_path
        wiki_page = find_page(title, parent, version_id)
        raise RepoActionError, 'File query failed' if wiki_page.blank?

        # create wiki_sort if not exist
        path = File.join(wiki_page.parent.to_s, wiki_page.title.to_s)
        wiki_sort ||= WikiSort.create_by_path(path, @wiki_info.id) if path.present?
        wiki_sort.content = wiki_page.content
        if wiki_sort.wiki_data.blank? && (version_id.blank? || version_id == 'master')
          wiki_sort.update(version: wiki_page.version_id)
        end
      end
      wiki_sort
    end

    def update(sort_id, old_title, new_title, new_content, commit_message)
      wiki_sort = get_sorts_by_id(sort_id)
      raise RepoActionError, 'File Not Found' if wiki_sort.blank?

      extname = params[:extname].presence || Gitskiff::WikiPage::EXTNAME
      new_title = new_title.presence || wiki_sort.name
      parent_path = Pathname.new(wiki_sort.parent_path)

      file_path = parent_path.join(new_title + extname).to_s
      previous_path = parent_path.join(old_title + extname).to_s

      gollum_wiki.update_file(current_user, file_path, new_content, previous_path:, message: commit_message.presence)

      wiki_page = gollum_wiki.get_wiki_page(file_path)
      if wiki_page.present?
        wiki_sort.doc_versions.create(sha: wiki_page.version_id, description: wiki_page.message, creator_id: current_user.id, commit_at: wiki_page.created_at)
      end
      wiki_page
    end

    def create_file(title, parent, content: nil)
      if title.blank?
        idx = get_empty_file_number(parent)
        title = "#{FILE_EMPTY_NAME}(#{idx})"
      end

      extname = params[:extname].presence || Gitskiff::WikiPage::EXTNAME
      file_path = Pathname.new(parent.to_s).join(title + extname).to_s
      commit_message = params[:message].presence

      gollum_wiki.create_file(current_user, file_path, content.presence || CREATE_TOKEN, message: commit_message)

      gollum_wiki.get_wiki_page(file_path)
    end

    def create_folder(title, parent)
      file_path = Pathname.new(parent.to_s).join(title.strip_emoji).to_s

      gollum_wiki.create_dir(current_user, file_path)

      gollum_wiki.get_wiki_page(file_path, type: :tree)
    end

    private

    # '/a/b/c/' => 'a/b/c'
    def self.format_file_path(str)
      str.to_s.split('/').reject(&:blank?).join('/')
    end

    def get_empty_file_number(path)
      number = 1

      tree = gollum_wiki.tree(Gitskiff::Wiki::BRANCH, path)
      return number if tree.nil?

      nums = []
      tree.entries.each do |entry|
        next unless entry.name.start_with?(FILE_EMPTY_NAME)

        match = entry.name.match(Gitskiff::Regex::WIKI_COPY_NUMBER)
        nums << match[0].to_i if match.present?
      end

      return number if nums.blank?

      range_number = nums.max + 1
      ((1..range_number).to_a - nums).first
    end
  end
end
