# frozen_string_literal: true

require 'test_helper'

# Lfsd::UnlinkRepoJob: deleting a repository removes its links in lfsd, whose
# janitor then deletes the objects no other repository has. The enqueue on
# destroy is covered end to end by test/integration/git/lfs_test.rb.
class Lfsd::UnlinkRepoJobTest < ActiveSupport::TestCase
  test 'unlinks the repository through the lfsd client' do
    client = Object.new
    unlinked = []
    client.define_singleton_method(:unlink_repo) { |repo_id| unlinked << repo_id; 4 }
    stub_singleton_method(Lfsd::Client, :new) { client }

    Lfsd::UnlinkRepoJob.perform_now(12)

    assert_equal [ 12 ], unlinked
  ensure
    restore_singleton_method(Lfsd::Client, :new)
  end
end
