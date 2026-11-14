# frozen_string_literal: true

module Repos
  module Wikis
    class ListService < WikiService
      # authorized_sync is only used by post-receive for a write already
      # authorized by /allowed. It is not read from request parameters.
      def wikis(with_content = false, authorized_sync: false)
        return { code: 200, msg: [] } if gollum_wiki.blank? || !gollum_wiki.exists? || (!authorized_sync && !wiki_space.can?(:read, current_user))

        @wiki_pages = gollum_wiki.pages(@params[:version_id].presence || Gitskiff::Wiki::BRANCH)
        return { code: 200, msg: [] } if @wiki_pages.blank? && !authorized_sync
        @wiki_pages ||= []

        cache_wikis = Rails.cache.read(redis_key(with_content))
        return cache_wikis if cache_wikis.present?

        old_node_ids  = wiki_space.wiki_node_ids
        @new_node_ids = []
        @wikis        = []
        @ids          = []
        page_count    = 0

        @wiki_pages.each do |wiki_page|
          page_count += 1 unless wiki_page.title == '.keep'
          @pId, @parent_id, wiki_parent = 0, 0, wiki_page.parent
          build_folder_data(wiki_parent) if wiki_parent.present?
          next if wiki_page.title == '.keep'

          wiki_node = find_or_sync_node(wiki_page)

          @wikis << {
            id:       "000000000000#{wiki_page.title}",
            pId:      @pId,
            name:     wiki_page.title,
            parent:   wiki_page.parent,
            order:    wiki_node.sort_order,
            sort_id:  wiki_node.id,
            extname:  wiki_page.extname,
            isParent: false,
            isHidden: false,
            content:  with_content ? markup(wiki_page.filename, wiki_page.content, pipeline: :wiki) : ''
          }
        end

        result = { code: 200, msg: @wikis.sort_by { |w| w[:order].to_i }, count: page_count }
        Rails.cache.write(redis_key(with_content), result, expires_in: 3.days)

        stale_ids = old_node_ids.uniq - @new_node_ids.uniq
        if stale_ids.present?
          Gitskiff::AppLogger.info "wiki_list_delete: wiki_space_id: #{wiki_space.id} ids: #{stale_ids}"
          wiki_space.wiki_nodes.where(id: stale_ids).delete_all
        end

        result
      end

      private

      def build_folder_data(parent)
        unless parent.include?('/')
          return build_wikis(parent, parent, '')
        end

        parents = parent.split('/')
        parents.each_with_index do |name, level|
          sha    = level == 0 ? name : parents[0..level].join('-')
          parent_str = level == 0 ? '' : parents[0..level-1].join('/')
          build_wikis(name, sha, parent_str)
        end
      end

      def build_wikis(name, key, parent = '')
        sha_encryp = Digest::SHA1.hexdigest(key)[0..6]
        target     = @ids.find { |hs| hs[:id] == sha_encryp }

        if target.present?
          @parent_id = target[:node_id]
          @pId       = sha_encryp
          return
        end

        dir_path  = [ parent, name ].reject(&:blank?).join('/')
        wiki_node = find_or_sync_node(Gitskiff::WikiPage.new(gollum_wiki, Gitskiff::Wiki::BRANCH, dir_path, type: :tree))
        @wikis << {
          id:       sha_encryp,
          pId:      @pId,
          name:,
          parent:,
          sort_id:  wiki_node.id,
          order:    wiki_node.sort_order,
          isParent: true,
          extname:  nil,
          open:     false
        }
        @ids << { id: sha_encryp, node_id: wiki_node.id }
        @parent_id = wiki_node.id
        @pId       = sha_encryp
      end

      # wiki_page already carries its own path/title/extname/type — find the
      # matching WikiNode by name+parent, or create a bare one and let
      # sync_path_from! be the single place that fills in the path fields.
      def find_or_sync_node(wiki_page)
        wiki_node = wiki_space.wiki_nodes.find_by(name: wiki_page.title, parent_id: @parent_id)
        wiki_node ||= wiki_space.wiki_nodes.create!(
          name:      wiki_page.title,
          parent_id: @parent_id,
          team_id:   @team&.id.to_i,
          node_type: 'unknown',
          git_path:  wiki_page.path
        )
        wiki_node.sync_path_from!(wiki_page)
        @new_node_ids << wiki_node.id
        wiki_node
      end
    end
  end
end
