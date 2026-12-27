# frozen_string_literal: true

require_relative '../../test_helper'

# Reverting merged pull requests against integration Gitaly: the revert branch
# starts where the merge landed, so creating it never conflicts, whatever the
# merge method and whatever was committed since.
class PullRequestRevertIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-revert', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::DEVELOPER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'reverts', user: administrator,
                                                 files: { 'app.txt' => "1\n2\n3\n" }).tap do |r|
      r.update!(squash_enabled: true, rebase_enabled: true)
    end
  end

  def test_reverting_each_merge_method_restores_the_tree_from_before_the_merge
    %w[merge squash rebase].each do |strategy|
      pull = two_commit_pull_request("itest revert #{strategy}")
      before = tree_of(repo.default_branch)
      merge!(pull, strategy)

      result = revert(pull)
      assert result.success?, "#{strategy}: #{result.message}"
      reverting = result.payload[:pull_request].reload

      assert_equal pull.id, reverting.revert_id
      assert_equal "revert-pr-#{pull.iid}", reverting.source_branch
      assert_equal before, tree_of(reverting.source_branch), strategy
      merge!(reverting, 'merge')
      assert_equal before, tree_of(repo.default_branch), strategy
    end
  end

  def test_later_changes_to_the_same_lines_become_conflicts_of_the_revert
    pull = changing_pull_request('itest conflicting revert', "1\nfrom the pull request\n3\n")
    merge!(pull, 'squash')
    IntegrationTests::Fixtures.commit(
      repo, branch: repo.default_branch,
      files: [ { method: 'update', path: 'app.txt', content: "1\nchanged afterwards\n3\n" } ],
      message: 'itest: later change', user: administrator
    )

    result = revert(pull)

    assert result.success?, result.message
    reverting = result.payload[:pull_request]
    reverting.check_mergeability(recheck: true)
    assert_includes %w[can_be_resolve cannot_be_merged], reverting.reload.merge_status
  end

  def test_a_second_revert_is_refused_until_the_first_one_is_closed
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest revert twice')
    merge!(pull, 'merge')
    first = revert(pull).payload[:pull_request]

    second = revert(pull)
    refute second.success?
    assert_includes second.message, "!#{first.iid}"

    first.close!
    third = revert(pull)
    assert third.success?, third.message
    assert_equal "revert-pr-#{pull.iid}-2", third.payload[:pull_request].source_branch
  end

  def test_a_target_that_requires_review_still_gets_the_revert_opened
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest revert under review policy')
    merge!(pull, 'merge')
    policy = repo.branch_protection_policies.create!(
      name: 'itest revert approval', push_permission: 'no_one', merge_permission: 'admins',
      required_approval_count: 1, created_by: administrator
    )
    policy.targets.create!(repo:, target_type: 'exact', pattern: repo.default_branch,
                           normalized_pattern: repo.default_branch)
    policy.members.create!(repo:, user: bob, permission_type: 'reviewer')

    result = revert(pull)

    assert result.success?, result.message
    reverting = result.payload[:pull_request].reload
    assert reverting.need_check?
    assert_includes reverting.pr_reviewers.map(&:user_id), bob.id
  ensure
    policy&.destroy
  end

  def test_refusals_leave_no_branch_behind
    open_pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest revert open')
    refute revert(open_pull).success?

    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest revert refused')
    merge!(pull, 'merge')
    refute revert(pull, user: eve).success?

    stub_singleton_method(Repos::PullRequests::CreateService, :new) { |*| raise ActiveRecord::StatementInvalid, 'down' }
    assert_raises(ActiveRecord::StatementInvalid) { revert(pull) }
    refute repo.repository.raw_repository.find_branch("revert-pr-#{pull.iid}")
  ensure
    restore_singleton_method(Repos::PullRequests::CreateService, :new)
  end

  def test_the_web_action_redirects_to_the_new_pull_request
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest revert from the page')
    merge!(pull, 'merge')

    sign_in(alice)
    post "/#{repo.path_with_namespace}/pull/#{pull.iid}/revert"

    reverting = repo.pull_requests.find_by!(revert_id: pull.id)
    assert_redirected_to "/#{repo.path_with_namespace}/pull/#{reverting.iid}"
    follow_redirect!
    assert_response :success
    assert_select 'a[href=?]', "/#{repo.path_with_namespace}/pull/#{pull.iid}",
                  text: I18n.t('repos.pull_requests.show.reverts', iid: pull.iid)

    get "/#{repo.path_with_namespace}/pull/#{pull.iid}"
    assert_select 'a[href=?]', "/#{repo.path_with_namespace}/pull/#{reverting.iid}",
                  text: I18n.t('repos.pull_requests.show.merge.revert_open', iid: reverting.iid)
    assert_select 'form[action=?]', "/#{repo.path_with_namespace}/pull/#{pull.iid}/revert", count: 0

    reverting.close!
    get "/#{repo.path_with_namespace}/pull/#{pull.iid}"
    assert_select 'form[action=?]', "/#{repo.path_with_namespace}/pull/#{pull.iid}/revert", count: 1
  end

  private

  def revert(pull, user: alice)
    Repos::PullRequests::RevertService.new(repo, user).call(pull.reload)
  end

  def merge!(pull, strategy)
    result = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: strategy).call(pull.reload)
    assert result.success?, "#{strategy} merge failed: #{result.message}"
  end

  def tree_of(ref)
    repo.repository.raw_repository.commit(ref).tree_id
  end

  def two_commit_pull_request(title)
    source = "itest-src-#{SecureRandom.hex(4)}"
    %w[one two].each do |name|
      IntegrationTests::Fixtures.commit(
        repo, branch: source,
        files: [ { method: 'add', path: "itest/#{source}-#{name}.md", content: "#{name}\n" } ],
        message: "itest: #{name}", user: alice
      )
    end
    open_pull_request(title, source)
  end

  def changing_pull_request(title, content)
    source = "itest-src-#{SecureRandom.hex(4)}"
    IntegrationTests::Fixtures.commit(repo, branch: source,
                                            files: [ { method: 'update', path: 'app.txt', content: } ],
                                            message: "itest: #{title}", user: alice)
    open_pull_request(title, source)
  end

  def open_pull_request(title, source)
    params = { title:, source_branch: source, target_branch: repo.default_branch }
    Repos::PullRequests::CreateService.new(repo, alice, params).call.reload
  end
end
