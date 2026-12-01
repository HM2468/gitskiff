# frozen_string_literal: true

module Search
  module Tickets
    class ListFilter
      def self.apply(tickets, text, team:)
        query = Query.new(text.to_s, ticket: true)
        return tickets if query.mode == :none
        return exact_ident(tickets, query.text) if query.mode == :ident
        return FullTextService.new(team:).apply(tickets, query) if team && query.mode == :fulltext

        escaped = ActiveRecord::Base.sanitize_sql_like(query.text.downcase)
        tickets.joins_title.where('LOWER(fv_title.value_text) LIKE ?', "%#{escaped}%")
      end

      # The tickets an :ident query names exactly: "ISSUE-12" / "#issue-12"
      # by ident, "#12" by number (one per ticket type in a team list).
      def self.exact_ident(tickets, text)
        number = text.delete_prefix('#')
        return tickets.where(ident_iid: number.to_i) if number.match?(Gitskiff::Regex::ONLY_DIGITS)

        tickets.where_ident(text)
      end
    end
  end
end
