# frozen_string_literal: true

require 'test_helper'

# Commit dates come from Gitaly as a UNIX timestamp plus the committer's own
# offset; they must be shown in the application time zone, not a fixed one.
class GitObjectCommitTest < ActiveSupport::TestCase
  EPOCH = 1_794_814_551 # 2026-11-16 15:35:51 +0800

  def build_commit(timezone:)
    author = Gitaly::CommitAuthor.new(name: 'hm', email: 'hm@example.com',
                                      date: Google::Protobuf::Timestamp.new(seconds: EPOCH), timezone:)
    raw = Gitaly::GitCommit.new(id: 'a' * 40, subject: 's', body: 's', author:, committer: author)
    GitObject::Commit.new(nil, raw)
  end

  test 'dates keep the instant and use the application time zone' do
    [ '+0800', '-0500', '' ].each do |timezone|
      commit = build_commit(timezone:)

      assert_equal EPOCH, commit.authored_date.to_i, "instant for #{timezone.inspect}"
      assert_equal EPOCH, commit.committed_date.to_i
      assert_equal Time.zone, commit.authored_date.time_zone
      assert_equal Time.zone.at(EPOCH).iso8601, commit.authored_date.iso8601
    end
  end
end
