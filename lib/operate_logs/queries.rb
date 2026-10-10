module OperateLogs
  module Queries
    QUERY_MAP = {
      'Ticket'      => -> { OperateLogs::Queries::TicketQuery },
      'PullRequest' => -> { OperateLogs::Queries::PrQuery },
      'WikiEntry'   => -> { OperateLogs::Queries::WikiEntryQuery }
    }.freeze

    # Single entry point for all operate log queries.
    #
    # Examples:
    #   OperateLogs::Queries.for(ticket, current_user: user).call(params)
    #   OperateLogs::Queries.for(pr, current_user: user).call(ids: [1,2,3])
    def self.for(target, current_user:)
      target_type = target.class.name
      klass_fn = QUERY_MAP[target_type]
      raise ArgumentError, "No Query registered for target type '#{target_type}'" unless klass_fn
      klass_fn.call.new(target_key(target_type) => target, current_user:)
    end

    private_class_method def self.target_key(target_type)
      case target_type
      when 'Ticket'      then :ticket
      when 'PullRequest' then :pr
      when 'WikiEntry'   then :wiki_entry
      end
    end
  end
end
