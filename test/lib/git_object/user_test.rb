# frozen_string_literal: true

require 'test_helper'

# The Gitaly user of web operations carries the application time zone, so
# commits gitaly creates for them get that offset instead of +0000.
class GitObjectUserTest < ActiveSupport::TestCase
  test 'to_gitaly carries the application time zone' do
    gitaly_user = GitObject::User.new('alice', 'Alice', 'alice@example.com', 'user-1').to_gitaly

    assert_equal Time.zone.tzinfo.name, gitaly_user.timezone
    assert_equal 'user-1', gitaly_user.gl_id
    assert_equal 'alice', gitaly_user.gl_username
  end
end
