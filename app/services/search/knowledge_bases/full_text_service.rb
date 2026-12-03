# frozen_string_literal: true

module Search
  module KnowledgeBases
    class FullTextService
      include Pageable

      attr_reader :params, :has_more, :query

      def initialize(team:, user:, q:, page: nil, per_page: nil)
        @team, @user = team, user
        @params = { page:, per_page: }
        @query = Query.new(q)
        @has_more = false
      end

      def call
        return [] if query.mode == :none
        member = @user&.team_member(@team)
        return [] unless @user&.super_admin? || (member&.active? && member.team_role)

        @visible = TeamPolicy::Scope.new(@user, @team)
          .resolve_wiki_entries(@team.wiki_entries.without_deleted)
        documents = document_matches.limit(per_page + 1).offset((page - 1) * per_page)
        rows = WikiEntry.find_by_sql(headline_sql(documents.to_sql))
        @has_more = rows.length > per_page
        rows = rows.first(per_page)
        # One phrase pattern for the whole page, over every fragment's words.
        phrase = query.phrase(rows.flat_map { |entry| Highlight.words(entry.search_headline, entry.search_title) }) if query.mode == :fulltext
        results = rows.map do |entry|
          headline, title = if phrase
            [ Highlight.line(entry.search_headline, phrase), phrase.mark(entry.search_title) ]
                            else
            [ Highlight.substring_line(entry.search_body, query.text), Highlight.mark_literal(entry.search_title, query.text) ]
                            end
          { entry:, rank: entry.search_rank.to_f, headline: headline.to_s, title_html: (title if title.include?('<mark>')),
            match: 'content' }
        end
        if page == 1
          @visible.where(entry_type: %w[Folder AttachFile])
            .where('wiki_entries.name ILIKE ?', query.pattern)
            .order(:name, :id).limit(PAGE_SIZE_SM).each do |entry|
              results << { entry:, rank: 0.0, headline: '', match: 'name' }
            end
        end
        preload_metadata(results)
        results
      end

      private

      def document_matches
        scope = WikiEntry.where(id: @visible.select(:id), entry_type: 'Document')
          .joins('JOIN kb_documents d ON d.id = wiki_entries.target_id')
          .where('d.team_id = ?', @team.id)
        if query.mode == :fulltext
          scope.where("d.search_document @@ #{tsquery}")
            .select("wiki_entries.*, ts_rank_cd(d.search_document, #{tsquery}, 32) AS search_rank, d.updated_at AS search_updated_at")
            .order(Arel.sql('search_rank DESC, d.updated_at DESC, d.id DESC'))
        else
          scope.where('d.title ILIKE :pat OR left(d.body, 262144) ILIKE :pat', pat: query.pattern)
            .select('wiki_entries.*, 0.0 AS search_rank, d.updated_at AS search_updated_at')
            .order(Arel.sql('d.updated_at DESC, d.id DESC'))
        end
      end

      # MATERIALIZED keeps headline generation outside sorting and pagination.
      def headline_sql(page_sql)
        headline = if query.mode == :fulltext
          "ts_headline('english', left(d.body, 262144), #{tsquery}, #{quote(Highlight::SNIPPET_OPTIONS)}) AS search_headline, " \
            'd.title AS search_title'
                   else
          'left(d.body, 262144) AS search_body, d.title AS search_title'
                   end
        <<~SQL
          WITH page AS MATERIALIZED (#{page_sql})
          SELECT page.*, #{headline}
          FROM page JOIN kb_documents d ON d.id = page.target_id
          ORDER BY page.search_rank DESC, page.search_updated_at DESC, d.id DESC
        SQL
      end

      def tsquery
        query.tsquery_sql
      end

      def quote(value)
        ActiveRecord::Base.connection.quote(value)
      end

      def preload_metadata(results)
        entries = results.map { |r| r[:entry] }
        ActiveRecord::Associations::Preloader.new(records: entries, associations: :creator).call
        parents = @team.wiki_entries.without_deleted.where(parent_id: entries.map(&:id)).distinct.pluck(:parent_id).to_set
        folders = @visible.folders.index_by(&:id)
        results.each do |result|
          entry = result[:entry]
          path, seen, cursor = [], Set.new, entry.parent_id
          while (folder = folders[cursor]) && seen.add?(cursor)
            path.unshift({ id: folder.id, type: 'folder', name: folder.name })
            cursor = folder.parent_id
          end
          result[:breadcrumb] = path
          result[:has_children] = parents.include?(entry.id)
        end
      end
    end
  end
end
