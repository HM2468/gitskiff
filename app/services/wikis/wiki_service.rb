# encoding: utf-8

module Wikis
  class WikiService < Service::Base
    include MarkupHelper

    def get_wiki
      raise ValidationError, 'You do not have permission to write to the document' unless wiki_info && wiki_info.can?(:read, current_user)

      params[:version_id] ||= 'master'
      ActionService.call(:search, current_user, wiki_info, params)
    end

    # params example
    # {
    # }
    def create
      raise ValidationError, 'Invalid document repository' if gollum_wiki.nil?

      raise ValidationError, 'You do not have permission to write to the document' unless wiki_info && wiki_info.can?(:write, current_user)

      Validator.check!(:create, params)

      if params[:parent_id].to_i > 0
        parent_sort = WikiSort.find(params[:parent_id])
        parent_path = File.join(parent_sort.parent_path, parent_sort.name)
      end
      action = params[:type].to_i == 1 ? 'create_file' : 'create_folder'

      extname = '.md'
      content = params[:content].presence
      message = params.dig(:wiki, :message).presence
      wiki_page = ActionService.call(action, current_user, wiki_info, {
        title: params[:title], parent: parent_path, extname:, content:, message:
      })

      max_order = wiki_info.wiki_sorts.where(parent_id: params[:parent_id].to_i).maximum('order').to_i
      wiki_sort = wiki_info.wiki_sorts.create!(
        name: wiki_page.title,
        parent_id: params[:parent_id].to_i,
        order: max_order + 1,
        team_id: @team.try(:id).to_i,
        editor_id: current_user.id,
        creator_id: current_user.id,
        file_type: params[:type].to_i,
        last_edit_time: Time.current,
        extname: wiki_page.extname.presence
      )
      if content.present?
        wiki_sort.content = content
        WikiData.find_or_create_by(wiki_sort_id: wiki_sort.id).update!(content:)
      end
      [ wiki_sort, wiki_page ]
    end

    # params:
    #   wiki: {
    #     sort_id: 1
    #   }
    def update
      wiki = params[:wiki]
      new_title = wiki[:new_title].strip_emoji
      content = wiki[:content].blank? ? CREATE_TOKEN : wiki[:content]
      mentioned_user_ids = wiki[:mentioned_user_ids].to_s.split(',')
      # auth validator
      raise ValidationError, 'Parameter Error' if wiki.nil?

      raise ValidationError, 'You do not have permission to write to the document' unless wiki_info && wiki_info.can?(:write, current_user)

      # params validator
      wiki_sort = get_sorts_by_id(wiki[:sort_id])
      raise ValidationError, 'File has been deleted, please refresh and try again' if wiki_sort.blank?

      Validator.check!(:update, title: new_title)

      # conflict validator
      last_time = Time.zone.parse(wiki[:last_edit_time]) rescue nil
      if wiki[:force].to_i.zero? && last_time.present? && wiki_sort.last_edit_time.to_i != last_time.to_i && content != wiki_sort.content
        raise ConflictError, 'There was a conflict in the document during commit'

      end

      repo_payload = {
        sort_id: wiki_sort.id,
        old_title: wiki_sort.name,
        new_title:,
        new_content: content,
        commit_message: wiki[:message],
        extname: params[:extname] || get_extname(wiki_sort)
      }
      wiki_page = ActionService.call(:update, current_user, wiki_info, repo_payload)
      wiki_sort.content = wiki_page.content
      team = wiki_sort.team
      valid_mentioned_user_ids = team.present? ? team.all_users.where(id: mentioned_user_ids).pluck(:id) : []
      wiki_sort.update!(
        name: new_title,
        editing_user_id: nil,
        editor_id: current_user.id,
        file_type: WikiSort::FILE_TYPE,
        access_level: wiki[:access_level],
        last_edit_time: Time.current,
        version: wiki_page.try(:version_id),
        mentioned_user_ids: valid_mentioned_user_ids.join(',')
      )
      wiki_sort
    end

    # params
    #   old_path
    #   new_path
    #   title
    #   sort_id
    def rename
      wiki_sort = get_sorts_by_id(params[:sort_id].to_i)
      raise ValidationError, 'Invalid File' if wiki_sort.blank?

      raise ValidationError, 'You do not have permission to write to the document' unless wiki_info && wiki_info.can?(:write, current_user)

      if params[:new_title].blank? || params[:new_title].include?('/') || params[:new_title].length > 64
        raise ValidationError, 'Title is empty or contains /, please enter again'
      end
      new_title = params[:new_title]
      parent_path = wiki_sort.parent_path
      old_path = Pathname.new(parent_path).join(wiki_sort.title).to_s
      new_path = Pathname.new(parent_path).join(new_title).to_s.strip_emoji
      version = gollum_wiki.move_dir(current_user, new_path, old_path)
      wiki_sort.update!(name: new_title, version:)
      wiki_sort
    end

    # params
    def drag
      old_path = params[:old_path]
      new_path = params[:new_path]
      sort_id = params[:sort_id]
      parent_sort_id = params[:parent_sort_id].to_i
      raise ValidationError, 'You do not have permission to write to the document' unless wiki_info && wiki_info.can?(:write, current_user)

      wiki_sort = get_sorts_by_id(sort_id)
      return error 'Invalid node, please refresh and try again' if wiki_sort.blank?

      if wiki_sort.parent_id == parent_sort_id
        sorts = wiki_info.wiki_sorts.where(parent_id: wiki_sort.parent_id).order('"wiki_sorts".order asc')
        if params[:prev_id].blank? || params[:prev_id].to_i == 0
          up_order = sorts.first.order.to_i - 1
          wiki_sort.update_attribute(:order, up_order)
        else
          sorts_ids = sorts.pluck('"wiki_sorts".id')
          sorts_ids.reject! { |sort| sort == wiki_sort.id }
          up_index = sorts_ids.find_index { |s| s == params[:prev_id].to_i }
          sorts_ids.insert(up_index.to_i + 1, wiki_sort.id)
          sorts_ids.select!(&:present?)
          update_sort_order(sorts_ids, wiki_sort, nil)
        end
        Rails.cache.delete(redis_key)
      else
        if params[:is_file].to_i == 1
          old_path += (params[:extname].presence || get_extname(wiki_sort))
          new_path += (params[:extname].presence || get_extname(wiki_sort))
          version_id = gollum_wiki.move_file(current_user, new_path, old_path)
          wiki_sort.update(version: version_id) if version_id.present?
        else
          gollum_wiki.move_dir(current_user, new_path, old_path)
        end

        sorts_ids = wiki_info.wiki_sorts.where(parent_id: parent_sort_id).order('"wiki_sorts".order asc').pluck('"wiki_sorts".id')
        if params[:prev_id].present?
          up_index = sorts_ids.find_index { |s| s == params[:prev_id].to_i }
          sorts_ids.insert(up_index.to_i + 1, wiki_sort.id)
        else
          sorts_ids.insert(0, wiki_sort.id)
        end
        sorts_ids.select!(&:present?)
        update_sort_order(sorts_ids, wiki_sort, parent_sort_id)
      end
      wiki_sort.reload
    end

    def remark_edit
      wiki_sort = get_sorts_by_id(params[:sort_id])
      if wiki_sort.present?
        wiki_sort.update({ editing_user_id: current_user.id })
      end
      { code: 200, msg: 'success' }
    end

    def delete
      raise ValidationError, 'You do not have permission to write to the document' unless wiki_info && wiki_info.can?(:write, current_user)
      wiki_sort = get_sorts_by_id(params[:sort_id])
      raise ValidationError, 'File has been changed, please refresh to get the latest content' if wiki_sort.blank?

      file_path = Pathname.new(wiki_sort.parent_path).join(wiki_sort.name).to_s

      if params[:is_file].to_i == 1
        file_path += (params[:extname].presence || get_extname(wiki_sort, :delete))
        gollum_wiki.delete_file(current_user, file_path)
      else
        gollum_wiki.delete_dir(current_user, file_path)
      end

      delete_arr = []
      delete_arr.push(wiki_sort)
      delete_arr, _ = get_children(delete_arr, wiki_sort)
      if wiki_info.wiki_sorts.where(id: delete_arr.collect(&:id)).delete_all
        wiki_sort.wiki_info.update(last_updated_at: Time.current)
      end
    end

    def history(options)
      wiki_sort = get_sorts_by_id(params[:sort_id])
      raise ValidationError, 'Invalid file -1' unless wiki_sort

      wiki_title, parent = wiki_sort.title, wiki_sort.parent_path
      params[:extname] = wiki_sort.extname.presence || '.md'
      wiki_page = find_page(wiki_title, parent)

      raise ValidationError, 'Invalid file -2' if wiki_page.nil?
      raise ValidationError, 'Cannot find the history record' if wiki_page.versions.blank?

      file_path = parent.present? ? File.join(parent, wiki_title) : wiki_title
      commits = wiki_page.versions(options).select do |commit|
        find_page_by_path(file_path, commit.id).present?
      end
      total_count = wiki_page.commit_total(options)
      [ commits, total_count ]
    end

    def update_access
      wiki_sort = wiki_info.wiki_sorts.find_by_id(params[:sort_id])
      return error('Invalid File') if wiki_sort.blank?
      wiki_sort.update_attribute(:access_level, params[:access_level])
      { code: 200, msg: 'Update successful' }
    end

    def get_children(delete_arr, wiki_sort)
      @delete_count = @delete_count || 0
      parent_id = wiki_sort.id
      child_sorts = WikiSort.where('parent_id = ?', parent_id)
      if child_sorts.blank? && wiki_sort.name != '.keep'
        @delete_count = @delete_count + 1
      end

      child_sorts.each do |sort|
        delete_arr.push(sort)
        get_children(delete_arr, sort)
      end
      [ delete_arr, @delete_count ]
    end

    def show_page
      return unless wiki_info && wiki_info.can?(:read, current_user) || wiki_info.public_to?(current_user)
      wiki_title = @params[:wiki_title]
      parent = @params[:parent]
      sort_id = @params[:sort_id]

      # find page in database
      if sort_id.present? && (wiki_sort = get_sorts_by_id(sort_id)).present?
        if wiki_sort.version.present? && wiki_sort.content.present?
          return wiki_sort
        else
          wiki_title = wiki_sort.name
          parent = wiki_sort.parent_path
        end
      end

      # find page in repo and update table if database non-exist
      wiki_page = find_page(wiki_title, parent)
      if wiki_sort.present?
        begin
          wiki_sort.content = wiki_page.content
          wiki_sort.update(version: wiki_page.version.id)
        rescue
        end
      end
      wiki_page
    end

    def member_path(user)
      return nil unless user
      if @team.present? && user.in_the_team?(@team)

      else
        user_profile_path(user)
      end
    end

    def redis_key(with_content = false)
      [ 'list_server_', forbidden_wikis.join(':'), wiki_info.id, with_content, wiki_info.last_updated_at.to_i ].join('@')
    end

    def forbidden_wikis
      return @forbidden_wikis unless @forbidden_wikis.nil?
      if current_user.present? && @repo.present? && !@repo.visibility_public?
        @forbidden_wikis = @repo.wiki_info.wiki_sorts.reject { |s| can_access_wiki_sort?(s) }.map(&:id)
      end
      @forbidden_wikis || []
    end

    def can_access_wiki_sort?(sort)
      return true if sort.access_level.to_i == WikiNode.statuses[:public]
      return can?(current_user, :admin_wiki, @repo) if sort.access_level.to_i == WikiNode.statuses[:admin_restricted]
      return can?(current_user, :write_wiki, @repo) if sort.access_level.to_i == WikiNode.statuses[:write_restricted]
      can?(current_user, :read_wiki, @repo)
    end

    def commit
      return @commit if @commit.present?
      if gollum_wiki.present? && gollum_wiki.exists? && gollum_wiki.commit.present?
        @commit = gollum_wiki.commit.short_id
      end
    end

    def update_sort_order(sort_ids, wiki_sort, parent_id = nil)
      id_order_hash = {}
      sort_ids.each_with_index { |id, order| id_order_hash[id] = order }
      wiki_info.wiki_sorts.where(id: sort_ids).each do |sort|
        update_params = { order: id_order_hash[sort.id] }
        update_params[:parent_id] = parent_id if parent_id && sort.id == wiki_sort.id && parent_id != sort.id
        sort.update(update_params)
      end
    end

    private
    def get_extname(wiki_sort, action = nil)
      return wiki_sort.extname if wiki_sort.extname.present?
      parent_path = wiki_sort.parent_path
      wiki_info = wiki_sort.wiki_info
      return unless wiki_info.present?

      filenames = if parent_path.blank?
               wiki_info.wiki.tree('master').entries.map(&:name)
                  else
               wiki_info.wiki.tree('master', parent_path).entries.map(&:name)
                  end
      filenames.each do |filename|
        if wiki_sort.name == filename.split('.')[0]
          extname = File.extname(filename)
          wiki_sort.update(extname:) unless action == :delete
          return extname
        end
      end

      Gitskiff::WikiPage::EXTNAME
    end
  end
end
