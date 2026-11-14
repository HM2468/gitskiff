# frozen_string_literal: true

module Activities
  class ContributionCalendar
    attr_reader :timezone, :from, :to, :scope

    def initialize(scope, year: nil, timezone: nil, now: Time.current)
      @scope = scope
      @timezone = timezone.presence || Time.zone.tzinfo.identifier
      raise ArgumentError, 'Invalid IANA timezone' unless TZInfo::Timezone.all_identifiers.include?(@timezone)

      @zone = ActiveSupport::TimeZone[@timezone]
      today = now.in_time_zone(@zone).to_date
      selected = year.to_i
      selected = today.year unless (2000..today.year).cover?(selected)
      @to = selected == today.year ? today : Date.new(selected, 12, 31)
      @from = selected == today.year ? (today - 1.year + 1.day) : Date.new(selected, 1, 1)
    end

    def call
      counts = between(from, to).group(date_expression).count.transform_keys(&:iso8601)
      { from: from.iso8601, to: to.iso8601, timezone:, total: counts.values.sum, contributions: counts }
    end

    def years
      scope.distinct.pluck(Arel.sql("EXTRACT(YEAR FROM #{local_timestamp})::int")).push(to.year).uniq.sort.reverse
    end

    def on_day(value)
      day = Date.iso8601(value)
      between(day, day)
    end

    private

    def between(first, last)
      scope.where(created_at: first.in_time_zone(@zone)...(last + 1.day).in_time_zone(@zone))
    end

    def local_timestamp
      zone = Event.connection.quote(timezone)
      "(events.created_at AT TIME ZONE 'UTC' AT TIME ZONE #{zone})"
    end

    def date_expression = Arel.sql("#{local_timestamp}::date")
  end
end
