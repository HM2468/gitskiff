# frozen_string_literal: true

module Repos
  module Wikis
    # Read-side queries over a repo wiki shared by the Web wiki pages and API
    # v2: page index, search, page history and content at a given version.
    # Permission checks stay with the caller (WikiSpace#can?(:read, user)).
    class ReadService < BaseService
      SHA_FORMAT = /\A[0-9a-f]{7,40}\z/i

      # Syncs wiki_nodes with the git tree (same as the Web wiki page tree),
      # then returns every node ordered for tree building
      def nodes
        # Import jobs may update the timestamp through another service
        # instance. Reload before deriving ListService's cache key.
        wiki_space.reload
        ListService.new(nil, current_user, wiki_space, {}).wikis
        wiki_space.wiki_nodes.where.not(node_type: 'unknown').order(:parent_id, :sort_order, :id)
      end

      def find_node(id)
        wiki_space.wiki_nodes.find_by(id:)
      end

      def title_matches(query)
        wiki_space.wiki_nodes.node_file.where('name ILIKE ?', like_pattern(query))
      end

      def path_matches(query)
        wiki_space.wiki_nodes.node_file.where('git_path ILIKE ?', like_pattern(query))
      end

      # Title or path matches, for a single paginated result list
      def search(query)
        title_matches(query).or(path_matches(query)).order(:name, :id)
      end

      # One page of the node's commit history: [commits, total_count]
      def history(node, page:, per_page:)
        wiki_page = git_page(node)
        return [ [], 0 ] if wiki_page.nil?

        options = { limit: per_page, offset: (page - 1) * per_page }
        [ wiki_page.versions(options), wiki_page.commit_total(options) ]
      end

      # [content, commit] of a file node at a commit, or nil when the sha is
      # malformed or the page does not exist at that version
      def version(node, sha)
        return unless node.file? && sha.to_s.match?(SHA_FORMAT)

        wiki_page = git_page(node, sha:)
        return if wiki_page.nil?

        raw_commit = gollum_wiki.repository.commit(sha)
        [ wiki_page.content, raw_commit && Commit.new(raw_commit) ]
      end

      private

      def git_page(node, sha: Gitskiff::Wiki::BRANCH)
        return if gollum_wiki.blank?

        gollum_wiki.get_wiki_page(node.git_path, sha:, type: node.file? ? :blob : :tree)
      end

      def like_pattern(query)
        "%#{ActiveRecord::Base.sanitize_sql_like(query.to_s.strip)}%"
      end
    end
  end
end
