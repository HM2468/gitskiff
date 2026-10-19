# frozen_string_literal: true

require_relative '../../test_helper'

# Conflict services and diff comments have no dedicated API endpoint, so these
# cases exercise their real Web/service entry points in-process.
class PullRequestConflictsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-conflicts', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'conflicts', user: administrator)
  end

  def test_list_conflicts_load_file_content_and_resolve_online
    path = 'README.md'
    source = "itest-conflict-#{SecureRandom.hex(4)}"
    IntegrationTests::Fixtures.commit(repo, branch: source,
                                            files: [ { method: 'update', path:, content: "source version\n" } ],
                                            message: 'itest: source conflict', user: alice)
    IntegrationTests::Fixtures.commit(repo, branch: repo.default_branch,
                                            files: [ { method: 'update', path:, content: "target version\n" } ],
                                            message: 'itest: target conflict', user: alice)
    pull = Repos::PullRequests::CreateService.new(repo, alice,
                                                  { title: 'itest conflict', source_branch: source,
                                                    target_branch: repo.default_branch }).call
    assert pull.persisted?, pull.errors.full_messages.to_sentence

    Repos::PullRequests::MergeabilityCheckService.new(pull).call
    assert_equal 'can_be_resolve', pull.reload.merge_status,
                 'text conflicts that the editor can handle are marked as resolvable'

    listing = Repos::PullRequests::Conflicts::ListService.new(alice, pull).call
    conflict = listing.fetch(:conflicts).sole
    assert_equal 'conflict', conflict[:status]
    assert_equal Gitskiff::EncodingHelper.encode!(path), conflict.dig(:ours, :path)
    assert_equal pull.diff_refs.head_sha, listing[:source_branch_sha]

    blob = Repos::PullRequests::Conflicts::BlobService.new(alice, pull, path: conflict.dig(:ours, :path)).call
    assert_equal "source version\n", blob.dig(:ours, :data)
    assert_includes blob.dig(:conflicts, :data), 'source version'
    assert_includes blob.dig(:conflicts, :data), 'target version'

    resolved = Repos::PullRequests::Conflicts::ResolveService.new(
      alice, pull,
      lastest_sha: pull.diff_refs.head_sha,
      entries: [ { file_path: conflict.dig(:ours, :path), content: "resolved version\n" } ],
      message: 'itest: resolve conflict', ip: '127.0.0.1'
    ).call
    assert_includes resolved.fetch(:pull_request_url), "/pull/#{pull.iid}"

    source_commit = repo.repository.commit(source)
    resolved_blob = repo.repository.blob_at(source_commit.id, path)
    assert_equal "resolved version\n", resolved_blob.data
  end

  def test_inline_diff_comment_keeps_its_file_and_line_position
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest diff position')
    path = "itest/#{pull.source_branch}.md"
    refs = pull.diff_refs

    sign_in alice
    post "/#{repo.path_with_namespace}/comments", params: {
      comment: {
        body: 'Please keep this line covered.', target_id: pull.id, target_type: 'PullRequest',
        diff_position_attributes: {
          new_path: path, old_path: path, new_line: 1,
          base_sha: refs.base_sha, start_sha: refs.start_sha, head_sha: refs.head_sha
        }
      }
    }, as: :json

    assert_response :success
    position = pull.reload.diff_positions.sole
    assert_equal path, position.new_path
    assert_equal 1, position.new_line
    assert_equal alice.id, position.author_id
    assert_equal 'Please keep this line covered.', position.comments.sole.body
  end
end
