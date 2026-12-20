# frozen_string_literal: true

require_relative '../test_helper'

# Path history (docs/path_history.md): a namespace rename writes one
# namespace_path_histories row and no repository row, a repository rename one
# repo_path_histories row, a transfer none and drops the repository's; the old
# addresses keep resolving through Repo.find_with_namespace — the lookup
# behind git access — an address that still belongs to someone is refused
# before the save, and a destroyed owner releases its addresses. Every case
# works on teams and users of its own: the cases are non-transactional and a
# rename is global.
class PathHistoryIntegrationTest < IntegrationTests::TestCase
  setup { sign_in administrator }

  def old_address_resolves?(repo, address)
    repo.id == Repo.find_with_namespace(address)&.id
  end

  def rename_team(team, new_path)
    put "/#{team.path}/settings/update_path", params: { path: new_path }
  end

  def rename_repo(repo, new_path)
    patch "/#{repo.path_with_namespace}/settings/basic", params: { repo: { path: new_path } }
  end

  def transfer_repo(repo, target_namespace)
    post "/#{repo.path_with_namespace}/settings/transfer",
         params: { confirm_name: repo.path_with_namespace, target_namespace: target_namespace.complete_path }
  end

  # No route takes an address that is no repository's (the route constraints
  # match current paths only), which the test environment raises instead of
  # answering 404
  def assert_page_not_found(path)
    assert_raises(ActionController::RoutingError) { get path }
  rescue Minitest::Assertion
    assert_response :not_found
  end

  # --- namespace ---------------------------------------------------------------

  def test_team_rename_writes_one_namespace_row_and_keeps_the_old_repository_addresses
    team = IntegrationTests::Fixtures.create_team('itest-ph-team')
    old_path = team.path
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-repo', user: administrator)

    rename_team(team, "#{old_path}-moved")
    assert_redirected_to "/#{old_path}-moved/settings"

    assert_equal [ old_path ], NsPathHistory.where(namespace_id: team.reload.namespace_id).pluck(:used_path),
                 'one row for the path the namespace left'
    assert_empty RepoPathHistory.where(repo_id: repo.id), 'a namespace rename writes no repository row'
    assert old_address_resolves?(repo, "#{old_path}/#{repo.path}"), 'the old namespace address resolves'
    assert old_address_resolves?(repo, "#{old_path}-moved/#{repo.path}"), 'so does the new one'

    # A repository created after the rename never had the old address
    created_later = IntegrationTests::Fixtures.create_repo(team, path: 'ph-created-later', user: administrator)
    assert_nil Repo.find_with_namespace("#{old_path}/#{created_later.path}")
    assert old_address_resolves?(created_later, "#{old_path}-moved/#{created_later.path}")
  end

  def test_renaming_a_team_back_drops_the_alias_it_takes_over
    team = IntegrationTests::Fixtures.create_team('itest-ph-team-back')
    first_path = team.path
    rename_team(team, "#{first_path}-moved")
    rename_team(team.reload, first_path)
    assert_redirected_to "/#{first_path}/settings"

    assert_equal [ "#{first_path}-moved" ], NsPathHistory.where(namespace_id: team.namespace_id).pluck(:used_path),
                 'the first path is current again; the one it left is the alias'
    assert_equal team.id, Namespace.find_by_path(first_path, kind: 'team')&.entity_id
  end

  # An address another namespace still holds as an alias is nobody's to take:
  # the live check and the create form refuse a new team at it, and another
  # team cannot be renamed to it
  def test_an_old_namespace_path_stays_with_its_owner
    team = IntegrationTests::Fixtures.create_team('itest-ph-held')
    old_path = team.path
    rename_team(team, "#{old_path}-moved")
    other = IntegrationTests::Fixtures.create_team('itest-ph-taker')

    get '/teams/possible_names', params: { ns: old_path }
    assert_response :success
    assert_equal false, response.parsed_body['available'], 'the live check reports the alias taken'

    assert_no_difference('Namespace.count') do
      post '/teams', params: { team: { name: old_path, path: old_path } }
    end
    assert_response :unprocessable_entity
    assert_includes flash[:alert], 'Address already exists'

    rename_team(other, old_path)
    assert_redirected_to "/#{other.path}/settings"
    assert_predicate flash[:alert], :present?
    assert_equal other.path, other.reload.path, 'the rename is refused'
    assert_empty NsPathHistory.where(namespace_id: other.namespace_id)
  end

  # A renamed user keeps its old address: one row on the user's namespace, the
  # old username still finds the user, nobody else may take it, and the user
  # may take it back
  def test_username_change_keeps_the_old_address
    user = IntegrationTests::Fixtures.create_user('itest-ph-user')
    old_username = user.username
    new_username = "#{old_username}-renamed"
    sign_in user

    put "/#{old_username}/settings/update_username", params: { username: new_username }
    assert_redirected_to "/#{new_username}/settings"

    namespace = Namespace.find_by!(kind: 'user', entity_id: user.id)
    assert_equal [ old_username ], NsPathHistory.where(namespace_id: namespace.id).pluck(:used_path)
    assert_equal user.id, User.find_by_username(old_username).id, 'the old username still finds the user'
    assert_equal user.id, User.find_by_username(new_username).id
    assert_equal user.id, Namespace.find_by_path(old_username, kind: 'user').entity_id
    assert_nil Namespace.find_by_path(old_username, kind: 'team'), 'the alias is not a team address'

    taker = IntegrationTests::Fixtures.create_user('itest-ph-taker')
    sign_in taker
    put "/#{taker.username}/settings/update_username", params: { username: old_username }
    assert_redirected_to "/#{taker.username}/settings", 'another user cannot take the old username'
    assert_predicate flash[:alert], :present?
    assert_equal taker.username, taker.reload.username

    sign_in user
    put "/#{new_username}/settings/update_username", params: { username: old_username }
    assert_redirected_to "/#{old_username}/settings", 'the owner takes it back'
    assert_equal [ new_username ], NsPathHistory.where(namespace_id: namespace.id).pluck(:used_path),
                 'the first username is current again; the one it left is the alias'
    assert_equal user.id, User.find_by_username(old_username).id
    assert_equal user.id, User.find_by_username(new_username).id
  end

  # --- repository ---------------------------------------------------------------

  def test_repo_rename_writes_one_row_and_keeps_the_old_address
    team = IntegrationTests::Fixtures.create_team('itest-ph-repo')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-rename-me', user: administrator)
    old_path = repo.path

    rename_repo(repo, 'ph-renamed')
    assert_response :redirect
    assert_equal 'ph-renamed', repo.reload.path

    row = RepoPathHistory.find_by(repo_id: repo.id)
    assert_equal [ old_path ], [ row&.used_path ], 'one row for the path the repository left'
    assert_equal team.namespace_id, row.namespace_id, 'keyed by the namespace id'
    assert old_address_resolves?(repo, "#{team.path}/#{old_path}"), 'the old address resolves'
    assert old_address_resolves?(repo, "#{team.path}/ph-renamed"), 'so does the new one'

    # Both halves renamed: the namespace is found through its alias, then the
    # repository through its own
    rename_team(team, "#{team.path}-moved")
    assert_redirected_to "/#{team.path}-moved/settings"
    assert old_address_resolves?(repo, "#{team.path}/#{old_path}"), 'the fully old address resolves'
    assert old_address_resolves?(repo, "#{team.path}-moved/ph-renamed"), 'so does the fully new one'
  end

  def test_renaming_a_repository_back_drops_the_alias_it_takes_over
    team = IntegrationTests::Fixtures.create_team('itest-ph-repo-back')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-back', user: administrator)
    rename_repo(repo, 'ph-back-renamed')
    rename_repo(repo.reload, 'ph-back')
    assert_response :redirect

    assert_equal [ 'ph-back-renamed' ], RepoPathHistory.where(repo_id: repo.id).pluck(:used_path),
                 'the first path is current again; the one it left is the alias'
    assert old_address_resolves?(repo, "#{team.path}/ph-back")
    assert old_address_resolves?(repo, "#{team.path}/ph-back-renamed")
  end

  # An old repository path stays with its repository: the create form's live
  # check, the create service and another repository's rename all refuse it
  def test_an_old_repository_path_stays_with_its_repository
    team = IntegrationTests::Fixtures.create_team('itest-ph-held-repo')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-held', user: administrator)
    old_path = repo.path
    rename_repo(repo, 'ph-held-renamed')
    other = IntegrationTests::Fixtures.create_repo(team, path: 'ph-other', user: administrator)

    get '/repos/check_path', params: { namespace_path: team.path, path: old_path }
    assert_response :success
    assert_equal({ 'available' => false, 'message' => I18n.t('repos.new.path_taken') }, response.parsed_body)

    created = Repos::CreateService.new(administrator, {
      repo: { name: old_path, path: old_path, namespace_path: team.path, visibility: 'private' }, readme: 1
    }).create
    assert created.errors.added?(:path, I18n.t('repos.errors.path_taken')), created.errors.full_messages.to_sentence
    assert_not Repo.exists?(namespace_id: team.namespace_id, path: old_path)

    rename_repo(other, old_path)
    assert_response :unprocessable_entity
    assert_includes flash[:alert], 'has already been taken'
    assert_equal 'ph-other', other.reload.path, 'the rename is refused'
    assert_empty RepoPathHistory.where(repo_id: other.id)
  end

  # A transfer is a new address: nothing is recorded, the repository's aliases
  # in the namespace it leaves are dropped, and no old address resolves
  def test_transfer_drops_the_old_addresses
    team = IntegrationTests::Fixtures.create_team('itest-ph-transfer')
    target = IntegrationTests::Fixtures.create_team('itest-ph-target')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-move-me', user: administrator)
    rename_repo(repo, 'ph-moved')
    old_address = repo.reload.path_with_namespace
    alias_address = "#{team.path}/ph-move-me"
    assert old_address_resolves?(repo, alias_address)

    transfer_repo(repo, target.namespace)
    assert_response :redirect
    assert_equal target.namespace_id, repo.reload.namespace_id

    assert_empty RepoPathHistory.where(repo_id: repo.id)
    assert_nil Repo.find_with_namespace(old_address), 'the old address is gone'
    assert_nil Repo.find_with_namespace(alias_address), 'and so is the earlier alias'
    assert old_address_resolves?(repo, "#{target.path}/ph-moved"), 'the new address resolves'
    assert_page_not_found(old_address)
  end

  # A transfer into a namespace where the path is another repository's alias
  # is refused like a rename onto one
  def test_transfer_onto_an_old_repository_path_is_refused
    team = IntegrationTests::Fixtures.create_team('itest-ph-transfer-held')
    target = IntegrationTests::Fixtures.create_team('itest-ph-target-held')
    holder = IntegrationTests::Fixtures.create_repo(target, path: 'ph-slot', user: administrator)
    rename_repo(holder, 'ph-slot-renamed')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-slot', user: administrator)

    transfer_repo(repo, target.namespace)
    assert_redirected_to "/#{repo.path_with_namespace}/settings/danger"
    assert_equal I18n.t('repos.transfer.errors.path_taken'), flash[:alert]
    assert_equal team.namespace_id, repo.reload.namespace_id, 'the repository did not move'
  end

  # A destroyed owner releases its addresses: the rows go with it and the
  # paths are free again
  def test_destroyed_owners_release_their_addresses
    team = IntegrationTests::Fixtures.create_team('itest-ph-destroy')
    old_path = team.path
    rename_team(team, "#{old_path}-moved")
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'ph-doomed', user: administrator)
    rename_repo(repo, 'ph-doomed-renamed')
    namespace_id = team.namespace_id
    repo.reload

    delete "/#{repo.path_with_namespace}/settings/danger", params: { confirm_name: repo.path_with_namespace }
    assert_response :redirect
    assert_empty RepoPathHistory.where(repo_id: repo.id)
    assert_equal false, Repo.exists_same_path_with_namespace?(namespace_id, 'ph-doomed'), 'the path is free again'

    Namespace.find(namespace_id).destroy!
    assert_empty NsPathHistory.where(namespace_id:)
    assert_nil Namespace.find_by_path(old_path)
    assert_equal false, Namespace.path_taken?(old_path), 'the path is free again'
  end
end
