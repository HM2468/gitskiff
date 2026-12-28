# frozen_string_literal: true

require 'test_helper'

# Day boundaries for a UTC server: the viewer's calendar date and the stored
# instants of a calendar-day ticket field.
class LocalDayTest < ActiveSupport::TestCase
  test 'zone takes IANA names and zone objects, anything else is UTC' do
    assert_equal 'Asia/Shanghai', LocalDay.zone('Asia/Shanghai').tzinfo.name
    shanghai = ActiveSupport::TimeZone['Asia/Shanghai']
    assert_same shanghai, LocalDay.zone(shanghai)
    assert_equal Time.zone, LocalDay.zone('Beijing'), 'Rails zone names are not IANA names'
    assert_equal Time.zone, LocalDay.zone('Mars/Olympus')
    assert_equal Time.zone, LocalDay.zone(nil)
  end

  test 'today is the calendar date in the given zone' do
    travel_to Time.utc(2030, 5, 1, 20, 0) do
      assert_equal Date.new(2030, 5, 2), LocalDay.today(LocalDay.zone('Asia/Shanghai'))
      assert_equal Date.new(2030, 5, 1), LocalDay.today(LocalDay.zone('America/New_York'))
      assert_equal Date.new(2030, 5, 1), LocalDay.today
    end
  end

  test 'a calendar day is stored from its UTC midnight to its UTC end of day' do
    range = LocalDay.day_range(Date.new(2030, 5, 1), Date.new(2030, 5, 7))

    assert_equal Time.utc(2030, 5, 1), range.begin
    assert_equal Time.utc(2030, 5, 7).end_of_day, range.end
    assert_equal Time.utc(2030, 5, 1), LocalDay.day_start(Date.new(2030, 5, 1))
  end
end
