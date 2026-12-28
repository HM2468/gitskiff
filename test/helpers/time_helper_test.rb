# frozen_string_literal: true

require 'test_helper'

# local_time_tag renders a UTC <time> the local-time controller converts in the
# browser; without JS the text must read as explicit UTC.
class TimeHelperTest < ActionView::TestCase
  include ApplicationHelper
  include TimeHelper

  INSTANT = Time.utc(2026, 11, 16, 7, 35, 51)

  test 'renders a UTC datetime, the controller and a labeled UTC fallback' do
    html = Nokogiri::HTML.fragment(local_time_tag(INSTANT.in_time_zone('Asia/Shanghai'), format: :short, class: 'text-xs'))
    node = html.at_css('time')

    assert_equal '2026-11-16T07:35:51Z', node['datetime']
    assert_equal 'local-time', node['data-controller']
    assert_equal 'short', node['data-local-time-format-value']
    assert_equal 'text-xs', node['class']
    assert_equal "#{I18n.l(INSTANT, format: :short)} UTC", node.text
  end

  test 'date formats show the UTC day and relative falls back to the zone-free label' do
    assert_includes local_time_tag(INSTANT, format: :date_long), "#{I18n.l(INSTANT.to_date, format: :long)} UTC"
    assert_includes local_time_tag(1.hour.ago, format: :relative), time_ago_label(1.hour.ago)
    assert_nil local_time_tag(nil)
  end

  test 'config carries the locale patterns and plural forms for the browser' do
    config = I18n.with_locale(:en) { local_time_config }

    assert_equal I18n.t('time.formats.short', locale: :en), config[:time_formats][:short]
    assert_equal I18n.t('date.formats.long', locale: :en), config[:date_formats][:long]
    assert_equal({ one: '%{count} minute ago', other: '%{count} minutes ago' }, config[:relative]['minutes_ago'])
    assert_equal({ other: I18n.t('repos.time_ago.just_now', locale: :en) }, config[:relative]['just_now'])
  end
end
