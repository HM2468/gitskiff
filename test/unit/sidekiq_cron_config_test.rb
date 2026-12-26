# frozen_string_literal: true

require 'test_helper'

# Contract for config/sidekiq_cron.yml. Every scheduled class is an ActiveJob
# (ApplicationJob) subclass and each entry must declare `active_job: true`.
# sidekiq-cron persists that flag verbatim and only re-detects the job type
# while the class loads. When a boot happens mid-refactor and
# safe_constantize fails, the enqueue fallback branches on the stored flag:
# without it sidekiq-cron pushes a raw Sidekiq payload for an ActiveJob
# class, which the server can never execute (NoMethodError `jid=` before
# perform) yet retries for days; with it, the fallback wraps the job in
# ActiveJob::QueueAdapters::SidekiqAdapter::JobWrapper, which runs.
class SidekiqCronConfigTest < ActiveSupport::TestCase
  test 'every active-job entry declares active_job true so the enqueue fallback wraps it' do
    schedule = YAML.load_file(Rails.root.join('config/sidekiq_cron.yml'))

    assert_not_empty schedule, 'sidekiq_cron.yml has no entries'

    schedule.each do |name, entry|
      klass_name = entry.fetch('class')
      klass = klass_name.safe_constantize
      assert klass, "#{name}: scheduled class #{klass_name} does not exist"

      next unless klass < ActiveJob::Base

      assert entry['active_job'] == true,
             "#{name}: #{klass_name} is an ActiveJob subclass; declare " \
             "`active_job: true` so sidekiq-cron's enqueue fallback wraps it " \
             'instead of pushing a raw payload that dies on jid= and retries for days'
    end
  end

  test 'the schedule runs in GITSKIFF_CRON_TIME_ZONE, UTC when unset' do
    schedule = { 'nightly' => { 'cron' => '0 3 * * *', 'class' => 'X' } }
    after = Time.utc(2026, 12, 26, 12)
    next_run = lambda do |zone|
      with_cron_time_zone(zone) do
        cron = Gitskiff::CronTimeZone.apply(schedule).dig('nightly', 'cron')
        Fugit.do_parse_cronish(cron).next_time(after).to_t.utc
      end
    end

    assert_equal Time.utc(2026, 12, 26, 19), next_run.call('Asia/Shanghai')
    assert_equal Time.utc(2026, 12, 27, 3), next_run.call(nil)
    assert_raises(TZInfo::InvalidTimezoneIdentifier) { next_run.call('Asia/Shangai') }
  end

  private

  def with_cron_time_zone(zone)
    previous = ENV[Gitskiff::CronTimeZone::ENV_KEY]
    ENV[Gitskiff::CronTimeZone::ENV_KEY] = zone
    yield
  ensure
    ENV[Gitskiff::CronTimeZone::ENV_KEY] = previous
  end
end
