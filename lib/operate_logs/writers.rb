module OperateLogs
  module Writers
    AC = OperateLogs::ActionCode

    WRITER_MAP = {
      'Ticket'      => -> { OperateLogs::Writers::TicketWriter },
      'PullRequest' => -> { OperateLogs::Writers::PrWriter },
      'Repo'        => -> { OperateLogs::Writers::RepoWriter },
      'WikiEntry'   => -> { OperateLogs::Writers::WikiEntryWriter }
    }.freeze

    # Single entry point for all operate log writes.
    #
    # For attribute-change batch logs driven by after_save, use from_changes instead:
    #   OperateLogs::Writers.from_changes(ticket, user: user)
    #
    # Examples:
    #   OperateLogs::Writers.record(ticket, user: user, action: AC::TICKET_ADD_LABEL, after: label)
    #   OperateLogs::Writers.record(pr, user: user, action: AC::PR_MERGE, merge_method: 'squash')
    def self.record(target, user:, action:, **opts)
      writer_class = resolve_writer(target)
      writer_class.new(target:, user:, action_code: action, **opts).write
    end

    # Batch write for rows already built as plain hashes (e.g. bulk label removal).
    def self.bulk_write(rows)
      BaseWriter.bulk_write(rows)
    end

    # Triggered from after_save: derives log entries from previous_changes.
    def self.from_changes(ticket, user:, through: nil)
      TicketWriter.from_changes(ticket, user:, through:)
    end

    # Bulk version for batch ticket operations.
    def self.from_changes_for(tickets, through: nil)
      tickets.each do |ticket|
        next if ticket.skip_notify
        TicketWriter.from_changes(ticket, user: ticket.updated_by, through:)
      end
    end

    private_class_method def self.resolve_writer(target)
      target_type = target.is_a?(String) ? target : target.class.name
      klass_fn = WRITER_MAP[target_type]
      raise ArgumentError, "No Writer registered for target type '#{target_type}'" unless klass_fn
      klass_fn.call
    end
  end
end
