module OperateLogs
  module Queries
    class KbEntryQuery < TicketQuery
      def initialize(kb_entry:, current_user:)
        super(ticket: kb_entry, current_user:)
      end
    end
  end
end
