# frozen_string_literal: true

module Search
  module Tickets
    class ListFilter
      def self.apply(tickets, text, team:)
        query = Query.new(text.to_s, ticket: true)
        return tickets if query.mode == :none
        return ident_search(tickets, query.text, team) if query.mode == :ident
        return FullTextService.new(team:).apply(tickets, query) if team && query.mode == :fulltext

        escaped = ActiveRecord::Base.sanitize_sql_like(query.text.downcase)
        tickets.joins_title.where('LOWER(fv_title.value_text) LIKE ?', "%#{escaped}%")
      end

      # A team list looks the ident up in the team; a personal repository's
      # issue list (no team) is already that repository's issues
      def self.ident_search(tickets, ident, team)
        team ? tickets.where_team_ident(team, ident) : tickets.where_ident(ident)
      end
    end
  end
end
