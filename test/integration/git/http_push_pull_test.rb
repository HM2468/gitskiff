# frozen_string_literal: true

require 'test_helper'
require 'socket'

# git over smart HTTP with a PAT embedded in the remote URL — the way users
# clone and push. Every request runs the production path: http-gate →
# /api/v1/internal/authorize/access (PAT scopes, repo permissions) → gitaly →
# pre-receive (branch protection) → post-receive → Git::PostReceiveJob
# (push events, PR refresh, branch / tag cleanup). See
# test/support/integration/git_client.rb.
class GitHttpPushPullTest < IntegrationTests::TestCase
  # One repo for the whole class: every case pushes on top of what the
  # previous ones left, so assertions target the refs a case wrote itself.
  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-git-http') }

  # Public repos in a team are owner-only, so this one lives under alice
  shared_fixture(:public_repo) do
    IntegrationTests::Fixtures.create_repo(alice, path: 'itest-git-http-public', visibility: 'public')
  end

  def api_base = repo_url(repo.path_with_namespace)

  # ---- clone / pull: authentication -----------------------------------------

  def test_clone_private_repo_with_pat
    work = git_clone(repo, user: alice)

    assert File.exist?(File.join(work.dir, 'README.md'))
    assert_equal repo.reload.repository.commit(repo.default_branch).id, git!(work, 'rev-parse', 'HEAD').strip
    assert AccessLog.exists?(repo_id: repo.id, user_id: alice.id, access_type: 'http_pull')
  end

  def test_clone_with_read_only_pat
    assert git_clone_result(repo, user: alice, token: token_for(alice, 'repo:read')).success?
  end

  def test_clone_is_refused_without_valid_credentials
    {
      'anonymous' => git_clone_result(repo, user: nil),
      'wrong token' => git_clone_result(repo, user: alice, token: 'gsk_not_a_real_token'),
      'no repo scope' => git_clone_result(repo, user: alice, token: token_for(alice, 'user:read')),
      'username of another user' => git_clone_result(repo, user: alice, username: bob.username)
    }.each do |label, result|
      refute result.success?, "#{label}: clone of a private repo was accepted:\n#{result.output}"
    end
  end

  # An API-audience OAuth token works as the password with the owner's
  # username or the conventional oauth2; any other username is refused
  def test_clone_with_oauth_token
    client = IntegrationTests::Fixtures.oauth_client(user: alice, scopes: 'repo:read')
    token = OauthAccessToken.create!(application: client, resource_owner_id: alice.id, expires_in: 3600,
                                     scopes: 'repo:read').plaintext_token

    assert git_clone_result(repo, user: alice, token:, username: 'oauth2').success?
    assert git_clone_result(repo, user: alice, token:).success?
    refute git_clone_result(repo, user: alice, token:, username: 'gitskiff.com').success?
  end

  def test_anonymous_clone_of_public_repo
    assert git_clone_result(public_repo, user: nil).success?
  end

  def test_anonymous_push_is_refused_on_public_repo
    work = git_clone(public_repo, user: nil)
    git_commit(work, message: 'anonymous', files: { 'anon.md' => "anon\n" })

    git_push(work, expect: :failure)
  end

  def test_pull_fetches_commits_pushed_by_someone_else
    reader = git_clone(repo, user: bob)
    writer = git_clone(repo, user: alice)
    sha = git_commit(writer, message: 'itest: for the reader', files: { 'news.md' => "news\n" })
    git_push(writer)

    git_pull(reader)
    assert_equal sha, git!(reader, 'rev-parse', 'HEAD').strip
    assert_equal "news\n", File.read(File.join(reader.dir, 'news.md'))
  end

  # ---- push: authorization ---------------------------------------------------

  def test_read_only_pat_cannot_push
    work = git_clone(repo, user: alice, token: token_for(alice, 'repo:read'))
    git_commit(work, message: 'read-only', files: { 'ro.md' => "ro\n" })

    git_push(work, expect: :failure)
    refute repo.reload.repository.commit(repo.default_branch).message.include?('read-only')
  end

  # dave (Member) reads team repos but cannot push to them; jenkins
  # (Contractor) is no repository member and cannot even clone
  def test_members_without_push_permission_are_refused
    work = git_clone(repo, user: dave)
    git_commit(work, message: 'push by demo-dave', files: { 'demo-dave.md' => "x\n" })

    git_push(work, expect: :failure)

    refute git_clone_result(repo, user: jenkins).success?,
           'contractor: clone of a private team repo was accepted'
  end

  # P5 B1: exercise team-role push rules through the real HTTP git gate. The
  # matrix runs here because RailsServer and its post-receive queue are owned
  # by the git lane alone.
  def test_team_role_matrix_allows_push_for_owner_manager_maintainer_and_developer
    manager = IntegrationTests::Fixtures.create_user('itest-push-manager')
    maintainer = IntegrationTests::Fixtures.create_user('itest-push-maintainer')
    team = IntegrationTests::Fixtures.create_team(
      'itest-push-matrix',
      members: { manager => TeamRole::MANAGER, maintainer => TeamRole::MAINTAINER,
                 alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER, carol => TeamRole::CONTRACTOR }
    )
    matrix_repo = IntegrationTests::Fixtures.create_repo(team, path: 'push-matrix', user: administrator)

    [ administrator, manager, maintainer, alice ].each do |user|
      work = git_clone(matrix_repo, user:)
      git_commit(work, message: "itest push #{user.username}",
                       files: { "#{user.username}.md" => "#{user.username}\n" })
      git_push(work)
    end

    work = git_clone(matrix_repo, user: bob)
    git_commit(work, message: 'itest denied push by demo-bob', files: { 'demo-bob-denied.md' => "demo-bob\n" })
    git_push(work, expect: :failure)

    # The contractor (carol) is no repository member: the clone itself is refused
    refute git_clone_result(matrix_repo, user: carol).success?,
           'contractor: clone of a private team repo was accepted'
  end

  # P5 B2: an actual git push emits the repo.push_code event and delivers its
  # webhook through the http-gate / post-receive path. The ephemeral local
  # receiver is allowed only for this test; URL-blocking behavior is covered
  # by test/lib/gitskiff/url_blocker_test.rb.
  def test_push_event_is_delivered_to_repo_webhook
    server = TCPServer.new('127.0.0.1', 0)
    receiver = Thread.new { read_webhook_request(server) }
    url = "http://127.0.0.1:#{server.addr[1]}/events"
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }
    sign_in alice

    post "/#{repo.path_with_namespace}/settings/web_hooks", params: {
      web_hook: { title: 'itest push receiver', url:, event_keys: [ 'repo.push_code' ] }
    }
    assert_response :redirect
    hook = repo.hooks.order(:id).last or flunk('the Web settings form created a repository hook')

    work = git_clone(repo, user: alice)
    git_commit(work, message: 'itest: webhook push', files: { 'webhook-push.md' => "webhook\n" })
    git_push(work)

    request = receiver.value
    assert_match(/\APOST \/events HTTP\//, request[:line])
    assert_equal 'repo.push_code', request[:payload]['event']
    assert_equal 'push', request[:payload]['object_type']
    assert_equal request[:payload]['delivery_id'].to_s, request[:headers]['X-Gitskiff-Delivery']
    delivery = hook.deliveries.find(request[:payload]['delivery_id'])
    assert delivery.delivered?
    assert_equal 'repo.push_code', delivery.notify_event.event_key
  ensure
    restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    receiver&.kill if receiver&.alive?
    receiver&.join
    server&.close
  end

  # Protects a branch of its own (the policy stays, so never the default
  # branch the other cases push to)
  def test_push_to_protected_branch_is_rejected_by_pre_receive
    frozen = "itest-frozen-#{SecureRandom.hex(4)}"
    work = git_clone(repo, user: alice)
    before = git_commit(work, message: 'itest: before the freeze', files: { "#{frozen}.md" => "x\n" }, branch: frozen)
    git_push(work)
    policy = BranchProtectionPolicy.create!(repo:, name: "itest #{frozen}", push_permission: 'no_one',
                                            created_by_id: alice.id)
    policy.targets.create!(repo:, target_type: 'exact', pattern: frozen)
    git_commit(work, message: 'itest: to a frozen branch', files: { "#{frozen}.md" => "y\n" })

    result = git_push(work, expect: :failure)
    assert_match(/pre-receive|protected/i, result.output)
    assert_equal before, api_get("#{api_base}/branch", name: frozen).json.dig('commit', 'id')

    # other branches stay open
    git_commit(work, message: 'itest: elsewhere', files: { 'elsewhere.md' => "x\n" }, branch: "#{frozen}-open")
    git_push(work)
  end

  # ---- push: what the post-receive does ----------------------------------------

  def test_push_to_default_branch
    work = git_clone(repo, user: alice)
    first = git_commit(work, message: 'itest: first', files: { 'docs/a.md' => "a\n" })
    second = git_commit(work, message: 'itest: second', files: { 'docs/b.md' => "b\n", 'docs/a.md' => nil })
    git_push(work)

    commits = api_get("#{api_base}/commits", per_page: 5)
    assert_status 200, commits
    assert_equal [second, first], commits.json.first(2).map { |c| c['id'] }

    tree = api_get("#{api_base}/tree", path: 'docs')
    assert_status 200, tree
    assert_equal %w[b.md], tree.json.dig('tree', 'files').map { |f| f['name'] }

    push = Event.where(repo_id: repo.id, author_id: alice.id, action: Event::PUSHED).last
    refute_nil push, 'the post-receive job records a push event'
    assert AccessLog.exists?(repo_id: repo.id, user_id: alice.id, access_type: 'http_push')
  end

  def test_push_and_delete_branch
    work = git_clone(repo, user: alice)
    sha = git_commit(work, message: 'itest: topic', files: { 'topic.md' => "topic\n" }, branch: 'itest-topic')
    git_push(work, 'itest-topic')

    branch = api_get("#{api_base}/branch", name: 'itest-topic')
    assert_status 200, branch
    assert_equal sha, branch.json.dig('commit', 'id')

    git_push(work, ':itest-topic')
    assert_error api_get("#{api_base}/branch", name: 'itest-topic'), 404, 'not_found'
  end

  def test_deleting_the_source_branch_closes_its_pull_request
    pr = IntegrationTests::Fixtures.pull_request(repo)
    work = git_clone(repo, user: alice)

    git_push(work, ":#{pr.source_branch}")
    assert pr.reload.closed?, "PR state is #{pr.state}"
  end

  def test_push_to_pull_request_source_branch_refreshes_it
    pr = IntegrationTests::Fixtures.pull_request(repo)
    work = git_clone(repo, user: alice)
    sha = git_commit(work, message: 'itest: review fixups', files: { 'fixup.md' => "fixup\n" }, branch: pr.source_branch)
    git_push(work)

    commits = api_get("#{api_base}/pulls/#{pr.iid}/commits", per_page: 10)
    assert_status 200, commits
    assert_equal sha, commits.json.first['id'], 'the pushed commit is the new PR head'
    assert_equal 2, commits.header('x-total-count').to_i
  end

  def test_push_and_delete_tag
    work = git_clone(repo, user: alice)
    sha = git_commit(work, message: 'itest: release me', files: { 'CHANGELOG.md' => "v1\n" })
    git_tag(work, 'itest-v1')
    git_push(work, 'HEAD', 'itest-v1')

    tag = api_get("#{api_base}/tag", name: 'itest-v1')
    assert_status 200, tag
    assert_equal sha, tag.json.dig('commit', 'id')
    assert Event.exists?(repo_id: repo.id, author_id: alice.id, action: Event::TAG_PUSHED)

    release = IntegrationTests::Fixtures.release(repo.reload, tag_version: 'itest-v1')
    git_push(work, ':refs/tags/itest-v1')
    assert_error api_get("#{api_base}/tag", name: 'itest-v1'), 404, 'not_found'
    refute Release.exists?(release.id), 'deleting the tag destroys its release'
  end

  # One push carrying several branches and tags at once — also the quickest
  # way to prepare git data for other cases.
  def test_batch_push_of_branches_and_tags
    work = git_clone(repo, user: alice)
    %w[itest-batch-a itest-batch-b itest-batch-c].each do |name|
      git_commit(work, message: "itest: #{name}", files: { "#{name}.md" => "#{name}\n" }, branch: name)
      git_tag(work, "#{name}-tag")
      git!(work, 'checkout', '--quiet', repo.default_branch)
    end
    git_push(work, '--all')
    git_push(work, '--tags')

    names = api_get("#{api_base}/branches", per_page: 100).json.map { |b| b['name'] }
    assert_empty %w[itest-batch-a itest-batch-b itest-batch-c] - names
    tags = api_get("#{api_base}/tags", per_page: 100).json.map { |t| t['name'] }
    assert_empty %w[itest-batch-a-tag itest-batch-b-tag itest-batch-c-tag] - tags
  end

  def test_non_fast_forward_push_is_rejected
    first = git_clone(repo, user: alice)
    second = git_clone(repo, user: alice)
    git_commit(first, message: 'itest: wins', files: { 'race.md' => "first\n" })
    git_push(first)
    git_commit(second, message: 'itest: loses', files: { 'race.md' => "second\n" })

    result = git_push(second, expect: :failure)
    assert_match(/rejected|non-fast-forward|fetch first/i, result.output)
  end

  private

  def read_webhook_request(server)
    client = server.accept
    line = client.gets.to_s
    headers = {}
    while (header = client.gets) && header != "\r\n"
      name, value = header.split(':', 2)
      headers[name] = value.to_s.strip
    end
    body = client.read(headers.fetch('Content-Length').to_i)
    client.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
    { line:, headers:, payload: JSON.parse(body) }
  ensure
    client&.close
  end
end
