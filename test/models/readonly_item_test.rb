# frozen_string_literal: true

require 'test_helper'

class ReadonlyItemTest < ActiveSupport::TestCase
  test 'readonly paths match exact paths and descendants at directory boundaries' do
    %w[docs docs/].each do |rule|
      items = [ ReadonlyItem.new(path: rule) ]
      %w[docs docs/ docs/a.txt docs/nested/b.txt].each do |path|
        assert ReadonlyItem.path_readonly?(items, path), "#{rule} should protect #{path}"
      end
      %w[docs-other/a.txt other/docs/a.txt].each do |path|
        assert_not ReadonlyItem.path_readonly?(items, path), "#{rule} should not protect #{path}"
      end
    end
  end
end
