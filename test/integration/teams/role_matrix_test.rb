# frozen_string_literal: true

require_relative '../../test_helper'

# Role checks cover the same repo, pull request, ticket, and settings actions
# through the policy layer plus the API / Web request boundaries. The demo
# team holds every builtin role (DemoSeed::ROLES), so each case acts as the
# seeded member of the role it checks; the repository and the pull request
# are the class's own inside it. Creating a repository in a team takes an
# active membership (TeamPolicy#create_repo!), so alice, the team owner,
# creates them; administrator reaches the same repositories as the instance
# super admin (User#repo_access_level answers Owner everywhere).
class TeamRoleMatrixIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'role-matrix', user: alice) }
  shared_fixture(:pull) { IntegrationTests::Fixtures.pull_request(repo, user: carol) }

  def role_users
    {
      TeamRole::OWNER => alice,
      TeamRole::MANAGER => bob,
      TeamRole::MAINTAINER => eve,
      TeamRole::DEVELOPER => carol,
      TeamRole::MEMBER => dave,
      TeamRole::CONTRACTOR => jenkins
    }
  end

  def test_builtin_role_matrix_for_repo_pull_request_ticket_and_settings
    expected = {
      TeamRole::OWNER => [ true, true, true, true, true ],
      TeamRole::MANAGER => [ true, true, true, true, true ],
      TeamRole::MAINTAINER => [ true, true, true, true, false ],
      TeamRole::DEVELOPER => [ true, true, true, true, false ],
      TeamRole::MEMBER => [ true, false, false, true, false ],
      # No repo bit: a contractor is no repository member — the private repo
      # is hidden, its API answers 403 / 404
      TeamRole::CONTRACTOR => [ false, false, false, false, false ]
    }

    role_users.each do |ident, user|
      repo_read, repo_write, merge_pr, create_ticket, settings = expected.fetch(ident)
      assert_equal repo_read, user.can?(:read, repo), "#{ident}: private repo read"
      assert_equal repo_write, user.can?(:push_code, repo), "#{ident}: repo write"
      assert_equal merge_pr, user.can?(:accept_pr, pull), "#{ident}: PR merge"
      assert_equal create_ticket, user.can?(:create_ticket, demo_team), "#{ident}: ticket write"
      assert_equal settings, demo_team.manageable_by?(user), "#{ident}: settings access"

      response = api_get(repo_url(repo.path_with_namespace), token: token_for(user))
      if repo_read
        assert_status 200, response
      else
        assert_includes [ 403, 404 ], response.status, "#{ident}: the private repo is not returned"
      end
    end
  end

  # The contractor is no repository member: the private repository, its wiki,
  # its pull requests and the tickets bound to it are hidden; an unbound team
  # ticket stays readable through the team ticket read bit, and an explicit
  # repo_members grant is what gives repository access
  def test_a_contractor_is_no_repository_member
    assert_equal RepoMember::NO_ACCESS, jenkins.repo_access_level(repo)
    assert_equal 'none', jenkins.repo_role(repo).repo_access_level_key, 'the contractor holds the no-access tier'
    assert_not_includes TeamPolicy::Scope.new(jenkins, demo_team.reload).resolve_repos.ids, repo.id
    assert_not RepoPolicy.new(jenkins, repo).read_ticket?
    assert_not RepoPolicy.new(jenkins, repo).read_wiki?
    assert_not PullRequestPolicy.new(jenkins, pull).read?

    bound = IntegrationTests::Fixtures.ticket(team: demo_team, user: carol, title: 'itest contractor bound ticket',
                                               repo_id: repo.id)
    assert_not TicketPolicy.new(jenkins, bound).read?, 'a team ticket bound to the private repo follows the repo'
    unbound = IntegrationTests::Fixtures.ticket(team: demo_team, user: carol, title: 'itest contractor unbound ticket')
    assert TicketPolicy.new(jenkins, unbound).read?, 'a team ticket without a repository follows the team'
    visible = TeamPolicy::Scope.new(jenkins, demo_team.reload).resolve_tickets.ids
    assert_not_includes visible, bound.id
    assert_includes visible, unbound.id

    public_repo = IntegrationTests::Fixtures.create_repo(demo_team, path: "itest-role-public-#{SecureRandom.hex(3)}",
                                                          user: alice, visibility: 'public')
    assert jenkins.can?(:read, public_repo), "a public team repo reads like anyone's"
    public_ticket = IntegrationTests::Fixtures.ticket(team: demo_team, user: carol,
                                                       title: 'itest contractor public ticket', repo_id: public_repo.id)
    assert TicketPolicy.new(jenkins, public_ticket).read?, 'a ticket bound to the public repo reads with it'
  end

  # What sets the maintainer apart from the developer: editing / closing
  # someone else's pull request (level 30), while every settings page stays
  # closed (40)
  def test_maintainer_edits_others_pull_requests_but_gets_no_settings
    maintainer_user = eve
    assert_equal RepoMember::MAINTAINER, maintainer_user.repo_access_level(repo)

    [ maintainer_user, bob, administrator ].each do |user|
      assert user.can?(:update_pull_request, repo), "#{user.username}: edit others' pull request"
      assert user.can?(:close_pull_request, repo), "#{user.username}: close others' pull request"
    end
    [ carol, dave, jenkins ].each do |user|
      assert_not user.can?(:update_pull_request, repo), "#{user.username}: edit others' pull request"
      assert_not user.can?(:close_pull_request, repo), "#{user.username}: close others' pull request"
    end

    assert maintainer_user.can?(:release_update, repo), 'releases are Repo Maintainer'
    assert_not maintainer_user.can?(:setting, repo), 'repo settings stay with Admin'
    assert_not maintainer_user.can?(:webhook, repo)
    assert_not maintainer_user.can?(:deploy_key, repo)
    assert_not maintainer_user.can?(:lfs, repo)
  end

  def test_ticket_write_permission_matches_role_matrix
    issue_type = demo_team.ticket_types.find_by!(type_name: 'issue')
    allowed = [ TeamRole::OWNER, TeamRole::MANAGER, TeamRole::MAINTAINER, TeamRole::DEVELOPER, TeamRole::MEMBER ]

    role_users.each do |ident, user|
      response = api_post("/teams/#{demo_team.path}/tickets",
                          { title: "itest #{ident} #{SecureRandom.hex(3)}", ticket_type_id: issue_type.id },
                          token: token_for(user))
      if allowed.include?(ident)
        assert_status 201, response
        assert_equal user.username, response.json.dig('author', 'username')
      else
        assert_error response, 403, 'forbidden'
      end
    end
  end

  def test_team_settings_page_follows_settings_permission
    role_users.each do |ident, user|
      sign_in user
      get "/#{demo_team.path}/settings"
      if [ TeamRole::OWNER, TeamRole::MANAGER ].include?(ident)
        assert_response :success, "#{ident} should manage team settings"
      else
        assert_response :forbidden, "#{ident} should not manage team settings"
      end
      sign_out user
    end
  end

  # --- the repository role ladder through the request boundary ---------------

  # Creating a repository in the team takes Repo Developer and above; a PUBLIC
  # one takes Repo Admin and above (TeamPolicy#open_source!) — the Web form
  # answers with the validation, the API with 403
  def test_creating_a_team_repository_follows_the_repository_role
    namespace_path = demo_team.namespace.complete_path

    member_form = { repo: { path: "itest-ladder-member-#{SecureRandom.hex(3)}", namespace_path:,
                            visibility: 'private' } }
    sign_in dave
    post '/repos', params: member_form
    assert_response :unprocessable_entity, 'Repo Viewer cannot create'
    assert_equal I18n.t('repos.errors.no_create_permission'), flash[:alert]
    refute Repo.exists?(namespace_id: demo_team.namespace.id, path: member_form[:repo][:path])

    public_path = "itest-ladder-public-#{SecureRandom.hex(3)}"
    public_form = { repo: { path: public_path, namespace_path:, visibility: 'public' } }
    sign_in carol
    post '/repos', params: public_form
    assert_response :unprocessable_entity, 'Repo Developer cannot create a public one'
    assert_equal I18n.t('repos.errors.public_repo_not_allowed'), flash[:alert]
    refute Repo.exists?(namespace_id: demo_team.namespace.id, path: public_path)

    sign_in bob
    post '/repos', params: public_form
    created = Repo.find_by!(namespace_id: demo_team.namespace.id, path: public_path)
    assert_redirected_to "/#{created.path_with_namespace}", 'Repo Admin creates a public one'
    assert created.visibility_public?

    developer_token = token_for(carol)
    assert_status 201, api_post("/namespaces/#{demo_team.path}/repos",
                                { path: "itest-ladder-api-#{SecureRandom.hex(4)}" }, token: developer_token)
    public_api = api_post("/namespaces/#{demo_team.path}/repos",
                          { path: "itest-ladder-api-public-#{SecureRandom.hex(4)}", visibility: 'public' }, token: developer_token)
    assert_error public_api, 403, 'forbidden'
    member_api = api_post("/namespaces/#{demo_team.path}/repos",
                          { path: "itest-ladder-api-member-#{SecureRandom.hex(4)}" }, token: token_for(dave))
    assert_error member_api, 403, 'forbidden'
  end

  # The danger zone is a settings page (Repo Admin): changing the visibility
  # and archiving take Repo Admin and above, transferring, deleting and
  # clearing Repo Owner only — and an archived repository is never cleared
  def test_the_danger_zone_follows_the_repository_role
    target = IntegrationTests::Fixtures.create_repo(demo_team, path: 'role-danger', user: alice)
    base = "/#{target.path_with_namespace}/settings"
    danger = "#{base}/danger"
    confirm = { confirm_name: target.path_with_namespace }

    sign_in eve
    get danger
    assert_response :forbidden, 'the danger zone needs Repo Admin'
    patch "#{base}/visibility", params: { repo: { visibility: 'public' } }
    assert_response :forbidden, 'Repo Maintainer cannot change the visibility'
    patch "#{base}/archive", params: { repo: { archived: '1' } }
    assert_response :forbidden, 'Repo Maintainer cannot archive'
    assert target.reload.visibility_private?
    refute target.archived?

    sign_in bob
    get danger
    assert_response :success, 'Repo Admin opens the danger zone'
    patch "#{base}/visibility", params: { repo: { visibility: 'public' } }
    assert_redirected_to danger
    assert target.reload.visibility_public?, 'Repo Admin changes the visibility'
    patch "#{base}/visibility", params: { repo: { visibility: 'private' } }
    assert_redirected_to danger

    post "#{base}/transfer", params: confirm.merge(target_namespace: bob.namespace.complete_path)
    assert_response :forbidden, 'transferring needs Repo Owner'
    delete danger, params: confirm
    assert_response :forbidden, 'deleting needs Repo Owner'
    post "#{base}/clear", params: confirm
    assert_response :forbidden, 'clearing needs Repo Owner'
    assert Repo.exists?(target.id), 'the repository stays'
    assert target.repository.has_visible_content?, 'so does its history'

    patch "#{base}/archive", params: { repo: { archived: '1' } }
    assert_redirected_to danger
    assert target.reload.archived?, 'Repo Admin archives'

    sign_in administrator
    post "#{base}/clear", params: confirm
    assert_redirected_to danger
    assert_equal I18n.t('repos.settings.danger.clear_archived'), flash[:alert], 'an archived repository is not cleared'
    assert target.repository.has_visible_content?

    sign_in bob
    patch "#{base}/archive", params: { repo: { archived: '0' } }
    assert_redirected_to danger
    refute target.reload.archived?, 'Repo Admin unarchives'

    sign_in administrator
    post "#{base}/clear", params: confirm
    assert_redirected_to "/#{target.path_with_namespace}"
    assert_equal I18n.t('repos.settings.danger.clear_success'), flash[:notice]
    assert Repo.exists?(target.id), 'clearing keeps the repository and its settings'
    target.reload.reload_repository # drop the Git repository memoized above
    refute target.repository.has_visible_content?, 'the history is gone'
    assert_empty target.repository.branches

    delete danger, params: confirm
    assert_response :redirect, 'Repo Owner deletes the repository'
    refute Repo.exists?(target.id)
  end

  # Comments: whoever reads a private team repository may comment (Repo
  # Viewer and above); deleting somebody else's comment takes Repo
  # Maintainer and above, its author always may
  def test_pull_request_comments_follow_the_repository_role
    comments_path = "/#{repo.path_with_namespace}/comments"
    latest_note = -> { Comment.where(target: pull).order(:id).last }

    sign_in dave
    post comments_path, params: { comment: { target_id: pull.id, body: 'itest viewer note' } }, as: :json
    assert_response :success, 'Repo Viewer comments on a private team repository'
    viewer_note = latest_note.call
    assert_equal [ dave.id, 'itest viewer note' ], [ viewer_note.author_id, viewer_note.body ]

    sign_in carol
    delete "#{comments_path}/#{viewer_note.id}"
    assert_response :forbidden, 'the pull request author with Repo Developer deletes nobody else\'s comment'
    assert Comment.exists?(viewer_note.id)

    sign_in eve
    delete "#{comments_path}/#{viewer_note.id}"
    assert_response :success, 'Repo Maintainer deletes it'
    assert_not Comment.exists?(viewer_note.id)

    post comments_path, params: { comment: { target_id: pull.id, body: 'itest maintainer note' } }, as: :json
    assert_response :success
    own_note = latest_note.call
    assert_equal eve.id, own_note.author_id

    sign_in dave
    delete "#{comments_path}/#{own_note.id}"
    assert_response :forbidden, 'Repo Viewer deletes nobody else\'s comment'
    assert Comment.exists?(own_note.id)

    post comments_path, params: { comment: { target_id: pull.id, body: 'itest second viewer note' } }, as: :json
    assert_response :success
    second_note = latest_note.call
    delete "#{comments_path}/#{second_note.id}"
    assert_response :success, 'the author deletes their own'
    assert_not Comment.exists?(second_note.id)
  end

  # An Admin grants repository members up to Repo Maintainer, an Owner any
  # level (RepoMemberPolicy#create! -> within_grant_ceiling?)
  def test_granting_repo_members_follows_the_grant_ceiling
    members_path = "/#{repo.path_with_namespace}/settings/members"
    maintainer_target = IntegrationTests::Fixtures.create_user('itest-ceiling-maintainer')
    admin_target = IntegrationTests::Fixtures.create_user('itest-ceiling-admin')
    owner_target = IntegrationTests::Fixtures.create_user('itest-ceiling-owner')

    sign_in bob
    post members_path, params: { user_ids: maintainer_target.id.to_s, repo_member: { access_level: 'maintainer' } }
    assert_redirected_to members_path
    assert repo.repo_members.find_by!(user_id: maintainer_target.id).level_maintainer?, 'an Admin grants Repo Maintainer'

    post members_path, params: { user_ids: admin_target.id.to_s, repo_member: { access_level: 'admin' } }
    assert_response :forbidden, 'an Admin cannot grant Repo Admin'
    refute repo.repo_members.exists?(user_id: admin_target.id)

    sign_in administrator
    post members_path, params: { user_ids: owner_target.id.to_s, repo_member: { access_level: 'owner' } }
    assert_redirected_to members_path
    assert repo.repo_members.find_by!(user_id: owner_target.id).level_owner?, 'the Owner grants ownership'
  end

  # The role form picks the repository role from a dropdown of six options —
  # no access (0) or one of the five repository roles — as
  # team_role[repo_access_level]; a level outside them is rejected, and a form
  # without the dropdown creates the role without repository access
  def test_the_role_form_stores_the_picked_repository_role
    # A team of its own: the case leaves the roles it creates behind
    team = IntegrationTests::Fixtures.create_team('itest-role-form')
    roles_path = "/#{team.path}/settings/roles"
    sign_in administrator

    created = {}
    { '40' => RepoMember::ADMIN, '30' => RepoMember::MAINTAINER, '0' => 0 }.each do |picked, level|
      name = "itest level #{SecureRandom.hex(3)}"
      post roles_path, params: { team_role: { name:, description: 'itest repository role', repo_access_level: picked } }
      assert_redirected_to roles_path, "picked #{picked}: created"
      created[picked] = TeamRole.find_by!(team_id: team.id, name:)
      assert_equal level, created[picked].repo_access_level, "picked #{picked}"
    end

    post roles_path, params: { team_role: { name: "itest level #{SecureRandom.hex(3)}", description: 'itest repository role' } }
    assert_redirected_to roles_path
    assert_equal 0, TeamRole.where(team_id: team.id).order(:id).last.repo_access_level, 'no dropdown in the form at all'

    post roles_path, params: { team_role: { name: 'itest bogus level', description: 'itest repository role',
                                            repo_access_level: '25' } }
    assert_response :unprocessable_entity, 'a level outside the six options is rejected'
    refute TeamRole.exists?(team_id: team.id, name: 'itest bogus level')

    role = created.fetch('40')
    put "#{roles_path}/#{role.id}", params: { team_role: { name: role.name, description: role.description,
                                                           repo_access_level: '20' } }
    assert_redirected_to roles_path
    assert_equal RepoMember::DEVELOPER, role.reload.repo_access_level, 'the update stores the newly picked level'
  end
end
