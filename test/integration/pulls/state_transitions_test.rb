# frozen_string_literal: true

require_relative '../../test_helper'

# Pull request state moves with no endpoint of their own: the push-time diff
# reload that closes a pull request whose target branch is gone, the close a
# branch deletion brings about (DeleteService), the state_event an update may
# name, and the state column as the one record the scopes and the tab counts
# read (a reopened pull request is an open one). All exercised in-process
# against real branches.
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

    # The ref can be gone without the pull request having been closed with it
    # (a deletion whose cascade failed, a ref removed outside Gitskiff): the
    # pull request stays open until something reloads its diffs
    repo.repository.rm_branch(pull.target_branch, alice)
    refute repo.repository.branch_exists?(pull.target_branch)
    assert_predicate pull.reload, :opened?

    Repos::PullRequests::ReloadDiffsService.new(pull, alice.id).call

    pull.reload
    assert_predicate pull, :closed?, 'the pull request is closed, not raised on'
    assert_predicate pull.closed_at, :present?
    assert_equal alice.id, pull.updated_by_id, 'the pusher is recorded as the one who closed it'
  end

  # Every way of deleting a branch closes the open pull requests hanging on
  # it: the Branches page and the API through DeleteService, like a push that
  # removes the ref and the merge box's delete-source-branch
  def test_deleting_a_branch_closes_the_open_pull_requests_on_it
    as_target = pull_on_own_target('itest target deleted')
    as_source = Repos::PullRequests::CreateService.new(repo, alice, { title: 'itest source deleted',
                                                                       source_branch: as_target.source_branch, target_branch: repo.default_branch }).call
    assert as_source.persisted?, as_source.errors.full_messages.to_sentence
    untouched = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest untouched')
    delete = ->(name) { Repos::Branches::DeleteService.new(repo, alice, branch_name: name).call }

    assert delete.call(as_target.target_branch).success?
    assert_predicate as_target.reload, :closed?, 'the one targeting the branch is closed'
    assert_equal alice.id, as_target.updated_by_id, 'the deleter is recorded as the one who closed it'
    assert_predicate as_source.reload, :opened?, 'the other one keeps its source branch for now'

    assert delete.call(as_target.source_branch).success?
    assert_predicate as_source.reload, :closed?, 'the one sourcing from the branch is closed'
    assert_predicate untouched.reload, :opened?, 'a pull request on other branches is left alone'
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

  # The state column is the one record of the state: there is no `reopened`
  # state (a reopened pull request is `opened`) and no integer mirror, so the
  # scopes, the tab counts and the list order read it alone
  def test_the_scopes_the_tab_counts_and_the_list_order_read_the_state_column_alone
    # Counts over a whole repository: one of its own, without the other cases' pulls
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'state-scopes', user: administrator)
    kept_open = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest stays open')
    reopened  = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest reopened')
    closed    = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest closed')
    merged    = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest merged')

    assert Repos::PullRequests::MergeService.new(repo, administrator, merge_type: 'merge').call(merged).success?
    close  = ->(pull) { Repos::PullRequests::UpdateService.new(repo, alice, { state_event: 'close' }).call(pull) }
    reopen = ->(pull) { Repos::PullRequests::UpdateService.new(repo, alice, { state_event: 'reopen' }).call(pull.reload) }
    assert close.call(closed).success?
    assert close.call(reopened).success?
    assert reopen.call(reopened).success?
    assert_predicate reopened.reload, :opened?

    assert_equal %w[opened merged closed opened], PullRequest.find([ kept_open.id, merged.id, closed.id, reopened.id ]).map(&:state)
    assert_equal [ kept_open.id, reopened.id ].sort, repo.pull_requests.opened.order(:id).ids
    assert_equal [ closed.id ], repo.pull_requests.closed.ids
    assert_equal [ merged.id ], repo.pull_requests.merged.ids
    refute_respond_to PullRequest, :reopened

    assert_equal({ opened_count: 2, merged_count: 1, closed_count: 1, total_count: 4 },
                 PullRequest.counts_by_state(repo.pull_requests))

    # Without a sort the list shows the open ones first, then merged, then closed
    listed = Gitskiff::FilterService.new(repo.pull_requests, { state: 'all' }, 'pull_request', alice).call
    assert_equal [ kept_open.id, reopened.id ].sort, listed.first(2).map(&:id).sort
    assert_equal [ merged.id, closed.id ], listed.last(2).map(&:id)
  end
end
