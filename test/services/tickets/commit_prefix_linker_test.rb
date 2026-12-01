# frozen_string_literal: true

require 'test_helper'

# Tickets::CommitPrefixLinker#backfill: commits pushed before the switch was
# turned on are linked to the "[ISSUE-12] …" ticket they open with, once.
class Tickets::CommitPrefixLinkerTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-prefix-link', members: { alice => TeamRole::DEVELOPER })
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'itest-prefix-link', user: administrator)
  end

  def test_backfill_links_earlier_commits_once
    ticket = IntegrationTests::Fixtures.ticket(team:, user: alice, title: 'itest backfill target')
    IntegrationTests::Fixtures.commit(repo, branch: 'itest-backfill', user: alice,
                                            files: [ { method: 'add', path: 'itest-backfill.md', content: 'x' } ],
                                            message: "[#{ticket.ident}] itest backfilled commit")
    linker = Tickets::CommitPrefixLinker.new(repo.reload)

    assert_equal 0, linker.backfill, 'nothing while the switch is off'
    repo.update!(commit_ticket_link_enabled: true)
    assert_equal 1, linker.backfill
    assert_equal 0, linker.backfill, 'a second run links nothing new'
    assert_equal 1, ticket.operate_logs.where(state_type: TicketOperateLog::STATE_TYPE[:link_commit]).count
  end
end
