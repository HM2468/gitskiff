# frozen_string_literal: true

require 'test_helper'

# test/integration_plan.rb lists every test file exactly once
class IntegrationPlanTest < ActiveSupport::TestCase
  def test_every_test_file_is_planned
    on_disk = Dir.glob('**/*_test.rb', base: TestOrdering::TEST_ROOT).sort

    assert_empty on_disk - IntegrationPlan.files, 'test files missing from test/integration_plan.rb'
    assert_empty IntegrationPlan.files - on_disk, 'test/integration_plan.rb lists files that do not exist'
  end

  def test_no_file_is_planned_twice
    duplicates = IntegrationPlan.files.tally.select { |_, count| count > 1 }.keys

    assert_empty duplicates, 'test/integration_plan.rb lists these files more than once'
  end
end
