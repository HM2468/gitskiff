# frozen_string_literal: true

require_relative '../../test_helper'

class GitPushRulesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-push-rules') }
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'push-rules', user: administrator)
  end
  shared_fixture(:archived_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'archived', user: administrator)
  end

  def test_commit_message_rule_rejects_bad_commit_and_accepts_matching_commit
    sign_in administrator
    patch "/#{repo.path_with_namespace}/settings/push_rules", params: {
      # Commit rules are evaluated in Rails /allowed before refs change.
      push_config: { restrict_commit_message: '1', commit_message_regex: '^validated: .+$' }
    }, as: :json
    assert_response :success
    assert repo.reload.push_config.restrict_commit_message?

    stub_singleton_method(Setting, :access_push_rules?) { |_repo_id| true }

    work = git_clone(repo, user: administrator)
    git_commit(work, message: 'not validated', files: { 'rejected.md' => "rejected\n" })
    git_push(work, expect: :failure)

    git!(work, 'reset', '--hard', "origin/#{repo.default_branch}")
    git!(work, 'checkout', '--quiet', '-b', "itest-valid-#{SecureRandom.hex(3)}",
         "origin/#{repo.default_branch}")
    git_commit(work, message: 'validated: accepted', files: { 'accepted.md' => "accepted\n" })
    git_push(work)
    assert repo.repository.branch_exists?(git!(work, 'branch', '--show-current').strip)
  ensure
    restore_singleton_method(Setting, :access_push_rules?)
    sign_out :user
  end

  # The author email must belong to some registered user — not necessarily
  # the pusher: alice's commit pushed by the administrator passes
  def test_registered_author_rule_rejects_unknown_authors
    sign_in administrator
    patch "/#{repo.path_with_namespace}/settings/push_rules", params: {
      push_config: { require_registered_author: '1', restrict_commit_message: '0' }
    }, as: :json
    assert_response :success
    assert repo.reload.push_config.require_registered_author?

    stub_singleton_method(Setting, :access_push_rules?) { |_repo_id| true }

    work = git_clone(repo, user: administrator)
    File.write(File.join(work.dir, 'ghost.md'), "ghost\n")
    git!(work, 'add', '--all')
    git!(work, '-c', 'user.email=itest-ghost@nowhere.invalid', 'commit', '--quiet', '--message', 'itest ghost author')
    assert_includes git_push(work, expect: :failure).output, 'does not belong to a registered user'

    git!(work, 'reset', '--hard', "origin/#{repo.default_branch}")
    File.write(File.join(work.dir, 'alice.md'), "alice\n")
    git!(work, 'add', '--all')
    git!(work, '-c', "user.email=#{alice.email}", 'commit', '--quiet', '--message', 'itest registered author')
    git_push(work)
  ensure
    restore_singleton_method(Setting, :access_push_rules?)
    repo.push_config&.update!(require_registered_author: false)
    sign_out :user
  end

  def test_archived_repository_rejects_git_push
    archived_repo.update!(archived: true)
    work = git_clone(archived_repo, user: administrator)
    git_commit(work, message: 'itest archived push', files: { 'archived-push.md' => "blocked\n" })

    git_push(work, expect: :failure)
    refute archived_repo.reload.repository.commit(archived_repo.default_branch).message.include?('itest archived push')
  end
end
