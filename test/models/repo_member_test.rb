# frozen_string_literal: true

require 'test_helper'

class RepoMemberTest < ActiveSupport::TestCase
  # access_level_was is the enum label ("owner"); the guard compares levels
  test 'the only owner of a repo cannot be demoted' do
    repo = Repo.new(id: 990_001, name: 'owner-guard', path: 'owner-guard', visibility: 'private')
    member = RepoMember.new(id: 990_002, repo:, repo_id: repo.id, user_id: 990_003, access_level: :owner)
    member.clear_changes_information
    member.access_level = :developer

    assert_not member.valid?(:update)
    assert_includes member.errors[:access_level], 'cannot demote the last owner of the repo'
  end
end
