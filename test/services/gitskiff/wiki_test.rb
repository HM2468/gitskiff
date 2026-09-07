# frozen_string_literal: true

require 'test_helper'

class GitskiffWikiTest < ActiveSupport::TestCase
  test 'updates a file without sending a previous path' do
    wiki = Gitskiff::Wiki.new(Object.new)
    captured = nil
    wiki.define_singleton_method(:multi_action) { |_user, **payload| captured = payload }

    wiki.update_file(:user, 'home page.md', 'updated', previous_path: 'home page.md')

    assert_equal 'Update home page.md', captured[:message]
    assert_equal [ { action: :update, file_path: 'home page.md', content: 'updated' } ], captured[:actions]
  end

  test 'sends the previous path when renaming a file' do
    wiki = Gitskiff::Wiki.new(Object.new)
    captured = nil
    wiki.define_singleton_method(:multi_action) { |_user, **payload| captured = payload }

    wiki.update_file(:user, 'new.md', 'updated', previous_path: 'old.md')

    assert_equal 'Rename old.md to new.md', captured[:message]
    assert_equal [ {
      action: :move,
      file_path: 'new.md',
      previous_path: 'old.md',
      content: 'updated',
      infer_content: false
    } ], captured[:actions]
  end
end
