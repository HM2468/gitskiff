# frozen_string_literal: true

module Search
  class TicketIndexer
    FIELD_KEYS = %w[cf_title cf_description].freeze
    BATCH_SIZE = 500

    def self.call(ticket)
      call_batch([ ticket.id ]) if ticket&.persisted? && !ticket.destroyed?
    end

    # Lock before reading source values so concurrent writes or backfills
    # cannot overwrite a newer snapshot with values read before the lock.
    def self.call_batch(ticket_ids)
      Ticket.transaction do
        tickets = Ticket.where(id: ticket_ids).where('team_id > 0').order(:id).lock.to_a
        return 0 if tickets.empty?

        values = TicketFieldValue.joins(:ticket_field)
          .joins('JOIN tickets ON tickets.id = ticket_field_values.ticket_id')
          .where(ticket_id: tickets.map(&:id), ticket_fields: { field_key: FIELD_KEYS })
          .where('ticket_fields.ticket_field_set_id = tickets.field_set_id')
          .pluck(:ticket_id, 'ticket_fields.field_key', :value_text)
          .each_with_object({}) { |(id, key, value), memo| (memo[id] ||= {})[key] = value }

        connection = TicketSearch.connection
        now = Time.current
        rows = tickets.map do |ticket|
          fields = values.fetch(ticket.id, {})
          [ ticket.id, ticket.team_id, fields['cf_title'].to_s, fields['cf_description'].to_s,
            ticket.updated_at, now ].map { |v| connection.quote(v) }.join(', ')
        end
        connection.execute(<<~SQL)
          INSERT INTO ticket_searches (ticket_id, team_id, title, body, source_updated_at, updated_at)
          VALUES #{rows.map { |row| "(#{row})" }.join(', ')}
          ON CONFLICT (ticket_id) DO UPDATE SET
            team_id = EXCLUDED.team_id,
            title = EXCLUDED.title,
            body = EXCLUDED.body,
            source_updated_at = EXCLUDED.source_updated_at,
            updated_at = EXCLUDED.updated_at
          WHERE (ticket_searches.title, ticket_searches.body, ticket_searches.team_id)
            IS DISTINCT FROM (EXCLUDED.title, EXCLUDED.body, EXCLUDED.team_id)
        SQL
        tickets.length
      end
    end

    def self.backfill(team_id: nil)
      tickets = Ticket.where('team_id > 0')
      tickets = tickets.where(team_id:) if team_id
      total = 0
      tickets.in_batches(of: BATCH_SIZE) do |batch|
        total += call_batch(batch.pluck(:id))
        yield total if block_given?
      end
      total
    end
  end
end
