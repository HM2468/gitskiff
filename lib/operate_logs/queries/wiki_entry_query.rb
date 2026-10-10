module OperateLogs
  module Queries
    class WikiEntryQuery < TicketQuery
      def initialize(wiki_entry:, current_user:)
        super(ticket: wiki_entry, current_user:)
      end
    end
  end
end
