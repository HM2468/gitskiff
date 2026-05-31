# frozen_string_literal: true

module Repos
  module Wikis
    class ListService < WikiService
      def wikis(with_content = false)
        return { code: 200, msg: [] } if gollum_wiki.blank? || !gollum_wiki.exists? || !wiki_space.can?(:read, current_user)

        @wiki_pages = gollum_wiki.pages(@params[:version_id].presence || Gitskiff::Wiki::BRANCH)
        return { code: 200, msg: [] } if @wiki_pages.blank?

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

          wiki_node = find_or_sync_node(wiki_page.title, WikiNode::FILE_TYPE, wiki_page.extname)
          next if forbidden_nodes.include?(wiki_node.id)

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
            content:  with_content ? markup(wiki_page.filename, wiki_page.content, pipeline: :wiki, not_change_ex_link: true) : ''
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
          return build_wikis(parent, parent, '', WikiNode::DIRECTORY_TYPE)
        end

        parents = parent.split('/')
        parents.each_with_index do |name, level|
          sha    = level == 0 ? name : parents[0..level].join('-')
          parent_str = level == 0 ? '' : parents[0..level-1].join('/')
          build_wikis(name, sha, parent_str, WikiNode::DIRECTORY_TYPE)
        end
      end

      def build_wikis(name, key, parent = '', node_type)
        sha_encryp = Digest::SHA1.hexdigest(key)[0..6]
        target     = @ids.find { |hs| hs[:id] == sha_encryp }

        if target.present?
          @parent_id = target[:node_id]
          @pId       = sha_encryp
          return
        end

        wiki_node = find_or_sync_node(name, node_type)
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

      def find_or_sync_node(name, node_type = WikiNode::FILE_TYPE, extname = nil)
        wiki_node = wiki_space.wiki_nodes.find_by(name:, parent_id: @parent_id)
        if wiki_node.blank?
          wiki_node = WikiNode.create(
            name:     name.strip_emoji,
            parent_id: @parent_id,
            team_id:  @team&.id.to_i,
            space_id: wiki_space.id,
            node_type:,
            extname:  extname.presence,
            git_path: [wiki_space.root_git_path, name].reject(&:blank?).join('/')
          )
        else
          wiki_node.update(node_type:) if wiki_node.node_type != node_type
        end
        @new_node_ids << wiki_node.id
        wiki_node
      end
    end
  end
end
