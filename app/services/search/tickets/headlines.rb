# frozen_string_literal: true

module Search
  module Tickets
    # Search-hit marking for the ticket list: per ticket on the current
    # page, the title with its hits marked and, when the description
    # matched, the one line of it holding the first hit. Full-text queries
    # use PG's ts_headline marks as they are; substring queries mark the
    # literal text. Tickets without a snapshot row (personal-repo issues)
    # stay unmarked.
    class Headlines
      UNMARKED = { title: nil, snippet: nil }.freeze

      def initialize(team:, query:)
        @team = team
        @query = query
      end

      # { ticket_id => { title: html, snippet: html or nil } }; title nil
      # when the ticket has no snapshot row (renders the plain title).
      def call(tickets)
        ids = tickets.map(&:id)
        return {} if ids.empty? || !%i[fulltext substring].include?(@query.mode)

        snapshot = TicketSearch.where(team_id: @team.id, ticket_id: ids).index_by(&:ticket_id)
        return {} if snapshot.empty?

        fragments = snapshot.transform_values { |row| headline(row.body) } if @query.mode == :fulltext
        phrase = @query.phrase(snapshot.flat_map { |id, row| Highlight.words(row.title, fragments[id]) }) if fragments
        tickets.to_h do |ticket|
          row = snapshot[ticket.id]
          [ ticket.id, row ? marks(row, phrase, fragments&.dig(ticket.id)) : UNMARKED ]
        end
      end

      private

      def marks(row, phrase, fragment)
        if phrase
          { title: phrase.mark(row.title), snippet: Highlight.line(fragment, phrase) }
        else
          { title: Highlight.mark_literal(row.title, @query.text),
            snippet: Highlight.substring_line(row.body, @query.text) }
        end
      end

      # ts_headline fragment of a body. The tsquery is already quoted by
      # Search::Query#tsquery_sql and the options are trusted constants.
      def headline(text)
        ActiveRecord::Base.connection.select_value(
          ActiveRecord::Base.sanitize_sql_array(
            [ "SELECT ts_headline('english', ?, #{@query.tsquery_sql}, ?)", text.to_s, Highlight::SNIPPET_OPTIONS ]
          )
        ).to_s
      end
    end
  end
end
