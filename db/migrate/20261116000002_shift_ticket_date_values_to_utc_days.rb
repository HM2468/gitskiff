# frozen_string_literal: true

# Ticket date / datetime field values are calendar days (date-only pickers).
# They were written while config.time_zone was 'Beijing', so day D sits at D
# 00:00 (or 23:59:59) Beijing — D-1 16:00 UTC. The server now runs in UTC and
# stores a day at its UTC midnight (LocalDay); move each value to the same
# wall-clock time in UTC. Beijing has no DST, so the shift is exactly 8 hours.
class ShiftTicketDateValuesToUtcDays < ActiveRecord::Migration[8.1]
  def up
    shift('+')
  end

  def down
    shift('-')
  end

  private

  def shift(sign)
    execute <<~SQL.squish
      UPDATE ticket_field_values fv
         SET value_dt = fv.value_dt #{sign} INTERVAL '8 hours'
        FROM ticket_fields f
       WHERE f.id = fv.field_id
         AND f.value_type IN ('date', 'datetime')
         AND fv.value_dt IS NOT NULL
    SQL
  end
end
