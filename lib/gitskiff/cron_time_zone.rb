# frozen_string_literal: true

module Gitskiff
  # The IANA time zone the daily and weekly jobs of config/sidekiq_cron.yml are
  # scheduled in (GITSKIFF_CRON_TIME_ZONE, UTC when unset), so they run while
  # the instance's users are away. It decides only when jobs start: the server
  # keeps running in UTC (config/boot.rb, config.time_zone), and so does
  # everything stored or shown.
  module CronTimeZone
    ENV_KEY = 'GITSKIFF_CRON_TIME_ZONE'

    module_function

    # Raises TZInfo::InvalidTimezoneIdentifier for a name that is not IANA's
    def name
      TZInfo::Timezone.get(ENV[ENV_KEY].presence || 'UTC').identifier
    end

    # The sidekiq-cron schedule with the zone appended to every expression,
    # the form sidekiq-cron reads a job's time zone from
    def apply(schedule)
      zone = name
      schedule.transform_values { |job| job.merge('cron' => "#{job['cron']} #{zone}") }
    end
  end
end
