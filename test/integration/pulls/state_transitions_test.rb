# frozen_string_literal: true

require_relative '../../test_helper'

# Pull request state moves with no endpoint of their own: the push-time diff
# reload that closes a pull request whose target branch is gone, and the
# state_event an update may name. Both are exercised in-process against real
# branches.
class PullRequestStateTransitionsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-pr-states', members: { alice => TeamRole::DEVELOPER })
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'states', user: administrator)
  end

  # A pull request on a target branch of its own, so that branch can be
  # deleted (the default branch cannot)
  def pull_on_own_target(title)
    suffix  = SecureRandom.hex(4)
    target  = "itest-target-#{suffix}"
    source  = "itest-source-#{suffix}"
    [ target, source ].each do |branch|
      IntegrationTests::Fixtures.commit(repo, branch:,
                                              files: [ { method: 'add', path: "itest/#{branch}.md", content: "#{branch}\n" } ],
                                              message: "itest: #{branch}", user: alice)
    end
    Repos::PullRequests::CreateService.new(repo, alice, { title:, source_branch: source, target_branch: target }).call
  end

  def test_a_push_time_reload_closes_a_pull_request_whose_target_branch_is_gone
    pull = pull_on_own_target('itest target gone')
    assert pull.persisted?, pull.errors.full_messages.to_sentence

    # The Branches page and the API delete through DeleteService, which only
    # marks the branch gone: the pull request stays open until something
    # reloads its diffs
    deleted = Repos::Branches::DeleteService.new(repo, alice, branch_name: pull.target_branch).call
    assert deleted.success?, deleted.message
    assert_predicate pull.reload, :opened?

    Repos::PullRequests::ReloadDiffsService.new(pull, alice.id).call

    pull.reload
    assert_predicate pull, :closed?, 'the pull request is closed, not raised on'
    assert_predicate pull.closed_at, :present?
    assert_equal alice.id, pull.updated_by_id, 'the pusher is recorded as the one who closed it'
  end

  def test_a_reload_keeps_a_pull_request_open_while_its_target_branch_exists
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest target present')

    Repos::PullRequests::ReloadDiffsService.new(pull, alice.id).call

    assert_predicate pull.reload, :opened?
  end

  def test_an_update_only_fires_a_state_event_the_pull_request_allows
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest state event')
    update = ->(event) { Repos::PullRequests::UpdateService.new(repo, alice, { state_event: event }).call(pull) }

    refused = update.call('merge')
    assert refused.error?, 'merge is the merge action\'s job, not an update'
    assert_equal I18n.t('repos.pull_requests.errors.invalid_state_event'), refused.message
    assert_equal 422, refused.http_status

    refused = update.call('reopen')
    assert refused.error?, 'an open pull request cannot be reopened'
    assert_predicate pull.reload, :opened?, 'a refused event leaves the state alone'

    assert update.call('close').success?
    assert_predicate pull.reload, :closed?

    assert update.call('reopen').success?
    assert_predicate pull.reload, :opened?
  end
end
