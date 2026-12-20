# frozen_string_literal: true

require_relative '../../test_helper'

class RepoTransferImportIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-repo-transfer') }
  shared_fixture(:target_team) { IntegrationTests::Fixtures.create_team('itest-repo-target') }

  setup { sign_in administrator }

  # A transfer is a new address, not a rename (docs/path_history.md): nothing
  # is recorded, the old address no longer resolves and its page is not
  # found; deleting removes the repository
  def test_transfer_drops_the_old_address_and_delete_removes_repo
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'transfer-me', user: administrator)
    old_path = repo.path_with_namespace
    target = target_team.namespace

    post "/#{old_path}/settings/transfer", params: {
      confirm_name: old_path, target_namespace: target.complete_path
    }
    assert_response :redirect
    assert_equal target.id, repo.reload.namespace_id
    assert_equal target_team.id, repo.team_id
    assert_nil Repo.find_with_namespace(old_path), 'the old address is gone'
    assert_empty RepoPathHistory.where(repo_id: repo.id)

    # No route takes an address that is no repository's (the route constraints
    # match current paths only), which the test environment raises instead of
    # answering 404
    begin
      get "/#{old_path}"
      assert_response :not_found, 'the old address is not redirected to the new one'
    rescue ActionController::RoutingError
      nil
    end

    current_path = repo.path_with_namespace
    delete "/#{current_path}/settings/danger", params: { confirm_name: current_path }
    assert_response :redirect
    assert_equal team_home_repos_path(namespace: target.path), URI(response.location).path, response.body
    assert_not Repo.uncached { Repo.exists?(repo.id) }
  end

  # Repository members are grants of the namespace a repository leaves: a
  # transfer drops every record. In a team everyone then acts by their team
  # role; a personal repository is owned through its new owner's record
  def test_transfer_resets_the_repository_members
    team_a = IntegrationTests::Fixtures.create_team('itest-transfer-a')
    team_b = IntegrationTests::Fixtures.create_team('itest-transfer-b')
    outsider = IntegrationTests::Fixtures.create_user('itest-transfer-outsider')
    service = Repos::Transfer::TransferService.new

    # personal -> team: the old owner keeps no Owner record
    repo = IntegrationTests::Fixtures.create_repo(bob, path: 'itest-transfer-members', user: bob)
    repo.repo_members.create!(user: outsider, access_level: :developer, invited_by: bob)
    service.transfer(repo, team_a, administrator.id)
    assert_empty repo.reload.repo_members
    refute RepoPolicy.new(bob, repo).destroy?, 'the former owner cannot delete it any more'
    assert_equal 0, outsider.repo_access_level(repo)

    # team -> team: grants made in team A do not follow it into team B
    repo.repo_members.create!(user: outsider, access_level: :owner, invited_by: administrator)
    service.transfer(repo, team_b, administrator.id)
    assert_empty repo.reload.repo_members
    refute RepoPolicy.new(User.find(outsider.id), repo).destroy?

    # team -> personal: only the new owner's Owner record
    repo.repo_members.create!(user: outsider, access_level: :developer, invited_by: administrator)
    service.transfer(repo, carol, administrator.id)
    repo.reload
    assert_equal [ [ carol.id, 'owner' ] ], repo.repo_members.pluck(:user_id, :access_level)
    assert RepoPolicy.new(carol, repo).destroy?
  end

  def test_repo_import_forks_a_local_gitaly_repository
    source = IntegrationTests::Fixtures.create_repo(team, path: 'import-source',
                                                    files: { 'itest-source.md' => 'source content' },
                                                    user: administrator)
    # Use the configured internal host so the URL blocker can recognize this
    # as an internal URL and CreateService can fork the local Gitaly repo.
    import_url = source.http_url_to_repo("http://#{Settings.gitskiff.host}:#{ENV.fetch('PORT', '3000')}")
    imported = Repos::CreateService.new(administrator, {
      repo: { name: 'itest-imported', path: 'itest-imported',
              namespace_path: team.path, import_url: }
    }).create

    assert imported.persisted?, "#{imported.errors.full_messages.to_sentence} (URL #{import_url}; forbidden=#{Gitskiff::UrlBlocker.forbidden_fetch_url?(import_url)})"
    assert_equal import_url, imported.import_url
    assert_equal source.repository.commit(source.default_branch).id,
                 imported.repository.commit(imported.default_branch).id
    assert_includes imported.repository.blob_at(imported.repository.commit(imported.default_branch).id,
                                                'itest-source.md').data,
                    'source content'
  end

  # --- remote URL import --------------------------------------------------------
  # There is no Web import form (docs/repo_import.md: operator-script scope);
  # Repos::CreateService is the entry point. The only remote Git host in the
  # stack is the http-gate on 127.0.0.1, which the SSRF guard rejects, so the
  # guard is asserted through the service and the fetch itself through the
  # real Repository::ImportJob, set up the way the service leaves it.

  def test_remote_import_url_on_a_local_address_is_rejected
    url = git_url("#{administrator.username}/anything")
    imported = Repos::CreateService.new(administrator, {
      repo: { name: 'itest-remote-blocked', path: 'itest-remote-blocked', namespace_path: team.path, import_url: url }
    }).create

    refute imported.persisted?
    assert imported.errors.of_kind?(:import_url, :is_forbidden_host), imported.errors.full_messages.to_sentence
    assert Gitskiff::UrlBlocker.forbidden_fetch_url?(url), 'the fetch guard of the service agrees'
  end

  def test_remote_import_job_fetches_branches_tags_and_history
    owner = IntegrationTests::Fixtures.create_user('itest-import-src')
    source = IntegrationTests::Fixtures.create_repo(owner, path: 'remote-source', user: owner, visibility: 'public',
                                                           files: { 'remote.md' => "remote content\n" })
    IntegrationTests::Fixtures.commit(source, branch: 'itest-feature', user: owner, message: 'itest: feature',
                                              files: [ { method: 'add', path: 'feature.md', content: "feature\n" } ])
    IntegrationTests::Fixtures.tag(source, name: 'v-itest-1', user: owner)
    source = Repo.find(source.id)

    imported = start_remote_import('itest-remote-imported', git_url(source))
    assert_equal 1, imported.import_state[:state], 'waiting while the job is queued'

    perform_remote_import(imported, git_url(source))

    imported = Repo.find(imported.id)
    assert_equal({ state: 3, state_text: 'Import completed', message: nil }, imported.import_state)
    assert_equal source.default_branch, imported.default_branch
    assert_equal source.repository.branch_names.sort, imported.repository.branch_names.sort
    assert_equal source.repository.tag_names, imported.repository.tag_names
    source.repository.branch_names.each do |name|
      assert_equal source.repository.commit(name).id, imported.repository.commit(name).id, "branch #{name}"
    end
    assert_equal "remote content\n",
                 imported.repository.blob_at(imported.repository.commit(imported.default_branch).id, 'remote.md').data
    assert imported.branches.exists?(name: 'itest-feature'), 'branch records are synced after the fetch'
  end

  def test_remote_import_job_without_access_ends_failed_and_empty
    owner = IntegrationTests::Fixtures.create_user('itest-import-private')
    source = IntegrationTests::Fixtures.create_repo(owner, path: 'private-source', user: owner)

    imported = start_remote_import('itest-remote-denied', git_url(source))
    perform_remote_import(imported, git_url(source))

    imported = Repo.find(imported.id)
    assert_equal 'account_error', imported.fetch_error_message
    assert_equal 4, imported.import_state[:state], imported.import_state.inspect
    assert_match(/account permissions/, imported.import_state[:message])
    assert imported.repository.empty?, 'nothing was fetched'
    assert_nil imported.last_push_at
  end

  private

  # The gate on 127.0.0.1 is the only remote Git host of the stack, and the
  # fetch pins a resolved address that must not be a loopback one
  # (UrlBlocker.resolved_address!): let exactly that remote through.
  def perform_remote_import(repo, url)
    host_port = ->(target) { target.to_s[%r{\Ahttps?://(?:[^@/]+@)?([^/]+)}, 1] }
    remote = host_port.call(url)
    original = Gitskiff::UrlBlocker.method(:resolved_address!)
    stub_singleton_method(Gitskiff::UrlBlocker, :resolved_address!) do |target|
      host_port.call(target) == remote ? '127.0.0.1' : original.call(target)
    end
    Repository::ImportJob.perform_now(repo.id, url, administrator.id)
  ensure
    restore_singleton_method(Gitskiff::UrlBlocker, :resolved_address!)
  end

  # An empty repo carrying the import URL and the fetch keys, the state
  # Repos::CreateService#import_repository leaves before the job runs
  def start_remote_import(path, url)
    IntegrationTests::GitClient.ensure_stack!
    repo = IntegrationTests::Fixtures.create_repo(team, path:, user: administrator, readme: false)
    repo.update_column(:import_url, url)
    repo.repo_fetch_key_cache(url, "itest-#{SecureRandom.hex(4)}")
    Repo.find(repo.id)
  end
end
