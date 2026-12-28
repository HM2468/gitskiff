# frozen_string_literal: true

# Calendar-day helpers for a UTC server (docs/coding_rules_general.md "Time zones").
#
# Instants are UTC; "today", "this week" and per-day groupings depend on the
# viewer's browser zone (an IANA name): an explicit `timezone` parameter for
# date-paged / date-grouped endpoints (as the contribution calendar takes),
# otherwise the `tz` cookie lib/time_format.js keeps for plain page loads.
#
# Ticket date fields (cf_deadline, cf_plan_started_at, ... — value_dt, filled
# with a date-only picker) are calendar dates: a day D is stored at D's UTC
# midnight (or end of day), so the same date reads back in every zone. Compare
# them with day_range / day_start built from the viewer's local date.
module LocalDay
  PARAM  = 'timezone'
  COOKIE = 'tz'

  module_function

  # ActiveSupport::TimeZone for an IANA name (the cookie) or a zone object;
  # UTC when blank or unknown.
  def zone(name)
    return name if name.is_a?(ActiveSupport::TimeZone)

    (ActiveSupport::TimeZone[name.to_s] if iana?(name)) || Time.zone
  end

  def iana?(name)
    name.present? && TZInfo::Timezone.all_identifiers.include?(name.to_s)
  end

  # The current calendar date in +zone+
  def today(zone = Time.zone)
    Time.current.in_time_zone(zone).to_date
  end

  # Stored instants covering the calendar dates first..last of a date field
  def day_range(first, last = first)
    day_start(first)..last.in_time_zone('UTC').end_of_day
  end

  # Stored instant at which calendar date +date+ begins in a date field
  def day_start(date)
    date.in_time_zone('UTC').beginning_of_day
  end
end
