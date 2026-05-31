# encoding: utf-8

module Wikis
  class ListService < WikiService
    def wikis(with_content = false)
      return { code: 200, msg: [] } if gollum_wiki.blank? || !gollum_wiki.exists? || !wiki_info.can?(:read, current_user)

      @wiki_pages = gollum_wiki.pages(@params[:version_id].presence || Gitskiff::Wiki::BRANCH)
      return { code: 200, msg: [] } if @wiki_pages.blank?

      cache_wikis = Rails.cache.read(redis_key(with_content))
      return cache_wikis if cache_wikis.present?

      old_wiki_sort_ids = wiki_info.wiki_sort_ids
      @new_wiki_sort_ids = []
      @wikis, @ids, page_count = [], [], 0
      @wiki_pages.each do |wiki_page|
        page_count = page_count + 1 unless wiki_page.title == '.keep'
        @pId, @parent_id, wiki_parent = 0, 0, wiki_page.parent
        build_folder_data(wiki_parent) if wiki_parent.present?
        next if wiki_page.title == '.keep'

        wikisort = wikisort(wiki_page.title, WikiSort::FILE_TYPE, wiki_page.extname)
        next if forbidden_wikis.include?(wikisort.id)
        @wikis << {
          id: "000000000000#{wiki_page.title}",
          pId: @pId,
          name: wiki_page.title,
          parent: wiki_page.parent,
          order: wikisort.order,
          sort_id: wikisort.id,
          extname: wiki_page.extname,
          isParent: false,
          isHidden: wiki_page.title == '.keep' ? true : false,
          content: with_content ? markup(wiki_page.filename, wiki_page.content, pipeline: :wiki, not_change_ex_link: true) : ''
        }
      end
      result = { code: 200, msg: insertion_sort(@wikis, :order), count: page_count }
      Rails.cache.write(redis_key(with_content), result, expires_in: 3.days)
      ids = old_wiki_sort_ids.uniq - @new_wiki_sort_ids.uniq
      if ids.present?
        Gitskiff::AppLogger.info "wiki_list_delete: wiki_info_id: #{wiki_info.id} ids: #{ids}"
        wiki_info.wiki_sorts.where(id: ids).delete_all
      end
      result
    end

    def build_folder_data(parent)
      return build_wikis(parent, parent, '', WikiSort::DIRECTORY_TYPE) unless parent.include?('/')
      parents = parent.split('/')
      parents.each_with_index do |name, level|
        sha = (level == 0) ? name : parents[0..level].join('-')
        parent = (level == 0) ? '' : parents[0..level-1].join('/')
        build_wikis(name, sha, parent, WikiSort::DIRECTORY_TYPE)
      end
    end

    def build_wikis(name, key, parent = '', file_type)
      sha_encryp = Digest::SHA1.hexdigest(key)[0..6]
      @target_id = @ids.find { |hs| hs[:id] == sha_encryp }
      if @target_id.present?
        @parent_id = @target_id[:sort_id]
        @pId = sha_encryp
        return
      end

      wikisort = wikisort(name, file_type)
      @wikis << {
        id: sha_encryp,
        pId: @pId,
        name:,
        parent:,
        sort_id: wikisort.id,
        order: wikisort.order,
        isParent: true,
        extname: nil,
        open: false
      }
      @ids << { id: sha_encryp, sort_id: wikisort.id }
      @parent_id = wikisort.id
      @pId = sha_encryp
    end

    def wikisort(name, file_type = WikiSort::FILE_TYPE, extname = nil)
      wiki_sort = @wiki_info.wiki_sorts.find_by_name_and_parent_id(name, @parent_id)
      if wiki_sort.blank?
        wiki_sort = WikiSort.create(
          name: name.strip_emoji,
          parent_id: @parent_id,
          team_id: @team.try(:id).to_i,
          info_id: @wiki_info.id,
          file_type:,
          extname: extname.presence
        )
      else
        if wiki_sort.file_type != file_type
          wiki_sort.update(file_type:)
        end
      end
      @new_wiki_sort_ids << wiki_sort.id
      wiki_sort
    end
  end
end
