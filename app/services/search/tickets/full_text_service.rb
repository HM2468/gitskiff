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

        scope = tickets.joins('JOIN ticket_searches ts ON ts.ticket_id = tickets.id')
                       .where("ts.document @@ #{query.tsquery_sql}")
        scope = scope.where('ts.team_id = ?', @team.id) if @team
        if explicit_sort
          scope.order(Arel.sql("#{rank(query)} DESC"))
        else
          scope.reorder(Arel.sql("#{rank(query)} DESC, tickets.updated_at DESC, tickets.id DESC"))
        end
      end

      private

      def rank(query)
        "ts_rank_cd(ts.document, #{query.tsquery_sql}, 32)"
      end
    end
  end
end
