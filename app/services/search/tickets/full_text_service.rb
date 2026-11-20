# frozen_string_literal: true

module Search
  module Tickets
    # Relation transform that narrows a visibility-filtered tickets relation
    # to full-text matches (title + description, via the ticket_searches
    # snapshot) and orders by relevance. The caller's relation must already
    # carry the ticket policy scope — this only joins the snapshot table, so
    # search results are always a subset of what the same list would show.
    # Relevance is not selected as a column: kaminari's total count and any
    # caller count stay plain COUNT(*) over the join.
    class FullTextService
      def initialize(team: nil)
        @team = team
      end

      # query — a Search::Query in :fulltext mode.
      # explicit_sort — the caller had the user pick a sort order: keep it and
      # only let relevance break ties; otherwise rank orders the result.
      def apply(tickets, query, explicit_sort: false)
        raise ArgumentError, 'full-text query required' unless query.mode == :fulltext

        @text = query.text
        scope = tickets.joins('JOIN ticket_searches ts ON ts.ticket_id = tickets.id')
                       .where("ts.document @@ #{tsquery}")
        scope = scope.where('ts.team_id = ?', @team.id) if @team
        if explicit_sort
          scope.order(Arel.sql("#{rank} DESC"))
        else
          scope.reorder(Arel.sql("#{rank} DESC, tickets.updated_at DESC, tickets.id DESC"))
        end
      end

      private

      def rank
        "ts_rank_cd(ts.document, #{tsquery}, 32)"
      end

      # The expression is quoted into the SQL (never a bind value): a bound
      # parameter would compare the expression's literal text, not its
      # tsquery result. sanitize_sql_array quotes the query text itself.
      def tsquery
        ActiveRecord::Base.sanitize_sql_array([ "websearch_to_tsquery('english', ?)", @text ])
      end
    end
  end
end
