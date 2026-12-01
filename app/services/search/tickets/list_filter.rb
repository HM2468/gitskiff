# frozen_string_literal: true

module Search
  module Tickets
    class ListFilter
      def self.apply(tickets, text, team:)
        query = Query.new(text.to_s, ticket: true)
        return tickets if query.mode == :none
        return tickets.exact_ident_search(query.text, team:) if query.mode == :ident
        return FullTextService.new(team:).apply(tickets, query) if team && query.mode == :fulltext

        escaped = ActiveRecord::Base.sanitize_sql_like(query.text.downcase)
        tickets.joins_title.where('LOWER(fv_title.value_text) LIKE ?', "%#{escaped}%")
      end
    end
  end
end
