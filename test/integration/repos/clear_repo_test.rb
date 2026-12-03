# frozen_string_literal: true

require_relative '../../test_helper'

# Repos::ClearService — the "Clear this repository" action of the danger
# zone (Repo Owner only): every ref, release, pull request, wiki page and
# issue of the repository goes, settings and members stay, a team ticket
# bound to the repository is only unbound. Cases run the service directly;
# the request boundary (403 by role, the archived guard) is in
# teams/role_matrix_test.rb.
class ReposClearIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:developer) { IntegrationTests::Fixtures.create_user('itest-clear-developer') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-clear-repo', members: { developer => TeamRole::DEVELOPER })
  end

  # A repository with everything a clear removes: history (two branches, a
  # tag), a release, a pull request with a comment, a wiki page, a bound team
  # ticket — and what stays: a description, a repo_members grant
  def filled_repository(path = 'clear-repo')
    IntegrationTests::Fixtures.create_repo(team, path:, user: administrator,
                                           files: { 'docs/clear.md' => "clear me\n" }).tap do |repo|
      IntegrationTests::Fixtures.commit(
        repo, branch: "itest-clear-#{SecureRandom.hex(2)}",
        files: [ { method: 'add', path: 'feature.md', content: "feature\n" } ],
        message: 'itest: a feature branch the clear removes', user: administrator
      )
      IntegrationTests::Fixtures.release(repo, title: 'itest clear release', user: administrator)
      pull = IntegrationTests::Fixtures.pull_request(repo, user: developer, title: 'itest clear pull request')
      Comments::CreateService.new(repo, developer, comment: { body: 'itest clear comment', repo_id: repo.id, target: pull }).call
      IntegrationTests::Fixtures.wiki_page(repo, title: 'clear-page', content: 'itest clear page', user: administrator)
      IntegrationTests::Fixtures.ticket(team:, user: developer, title: 'itest clear ticket', repo_id: repo.id)
      collaborator = IntegrationTests::Fixtures.create_user('itest-clear-collaborator')
      repo.repo_members.create!(user: collaborator, access_level: :developer, invited_by: administrator)
      repo.update!(description: 'itest kept description')
    end
  end

  def test_clear_empties_the_repository_and_keeps_settings_and_members
    repo = filled_repository
    branch_count = repo.branches.count
    ticket = repo.issues.sole

    assert branch_count >= 2, 'the fixture has a default and a feature branch'
    assert repo.repository.has_visible_content?
    assert repo.repository.tags.any?

    result = Repos::ClearService.new(repo, administrator).call

    assert result.success?, "clear failed: #{result.message}"
    repo.reload
    refute repo.repository.has_visible_content?, 'no history is left'
    assert_empty repo.repository.branches
    assert_empty repo.repository.tags
    assert_equal 0, repo.branches.count, 'the branch records go (was %d)' % branch_count
    assert_empty repo.releases
    assert_empty repo.pull_requests
    assert_empty Comment.where(repo_id: repo.id)
    assert_equal 0, repo.wiki_space.wiki_nodes.count, 'the wiki pages go'
    repo.wiki_space.wiki.reload_repository
    refute repo.wiki_space.wiki.repository.has_visible_content?, 'the wiki history is rebuilt empty'

    # A team ticket is the team's: bound to the repository, the clear only unbinds it
    assert Ticket.exists?(ticket.id)
    assert_equal 0, ticket.reload.repo_id

    # Settings and members stay
    assert_equal 'itest kept description', repo.description
    assert repo.repo_members.exists?(access_level: RepoMember::DEVELOPER)
    assert_equal team.id, repo.team_id

    # The activity log records the clear
    log = OperateLog.find_by(target: repo, state_type: OperateLogs::ActionCode::REPO_CLEAR)
    assert log, 'an operate log entry records the clear'
    assert_equal administrator.id, log.operated_by_id
    assert_equal 'repo_clear', OperateLogs::ActionCode.name_for(OperateLogs::ActionCode::REPO_CLEAR)
  end

  # Clearing is Repo Owner only: a developer's clear changes nothing
  def test_clear_is_for_the_repo_owner_only
    repo = filled_repository('clear-repo-denied')

    result = Repos::ClearService.new(repo, developer).call

    refute result.success?
    assert_equal 403, result.http_status
    assert repo.reload.repository.has_visible_content?, 'the history is untouched'
    assert_equal 1, repo.releases.count
    assert_equal 1, repo.pull_requests.count
    assert_equal 1, repo.issues.count
    assert_equal 1, repo.wiki_space.wiki_nodes.count
    assert_not OperateLog.exists?(target: repo, state_type: OperateLogs::ActionCode::REPO_CLEAR)
  end

  def test_an_archived_repository_is_not_cleared
    repo = filled_repository('clear-repo-archived')
    repo.update!(archived: true)

    result = Repos::ClearService.new(repo, administrator).call

    refute result.success?
    assert_equal I18n.t('repos.settings.danger.clear_archived'), result.message
    assert repo.repository.has_visible_content?, 'an archived repository keeps its history'
    assert_equal 1, repo.pull_requests.count
  ensure
    repo&.update!(archived: false)
  end

  # The records go in one transaction: a failure after they are gone rolls
  # them back, nothing is left half cleared
  def test_a_failure_rolls_the_records_back
    repo = filled_repository('clear-repo-rollback')
    stub_singleton_method(OperateLogs::Writers, :record) { |*| raise 'itest clear boom' }
    writer_stubbed = true

    result = Repos::ClearService.new(repo, administrator).call

    refute result.success?
    assert_equal 'itest clear boom', result.message
    repo.reload
    assert repo.repository.has_visible_content?, 'the history is untouched'
    assert_equal 1, repo.pull_requests.count
    assert_equal 1, repo.releases.count
    assert_equal 1, Comment.where(repo_id: repo.id).count
    assert_equal 1, repo.issues.where.not(repo_id: 0).count, 'the ticket stays bound'
  ensure
    restore_singleton_method(OperateLogs::Writers, :record) if writer_stubbed
  end
end
