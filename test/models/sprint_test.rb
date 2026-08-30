# frozen_string_literal: true

require 'test_helper'

class SprintTest < ActiveSupport::TestCase
  test 'requires an end date on or after the start date' do
    sprint = Sprint.new(title: 'Sprint 1', status: 'planned', start_date: Date.new(2026, 9, 14), end_date: Date.new(2026, 9, 1))

    assert_not sprint.valid?
    assert sprint.errors[:end_date].present?
  end

  test 'accepts the supported statuses' do
    Sprint::STATUSES.each do |status|
      sprint = Sprint.new(status: status)
      sprint.validate

      assert_empty sprint.errors[:status]
    end
  end

  test 'rejects an unsupported status' do
    sprint = Sprint.new(status: 'cancelled')
    sprint.validate

    assert sprint.errors[:status].present?
  end
end
