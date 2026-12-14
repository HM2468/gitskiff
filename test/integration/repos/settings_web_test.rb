# frozen_string_literal: true

require 'open3'
require 'tmpdir'
require_relative '../../test_helper'

# Web-only repository setup: the create-repo form, repo members and deploy
# keys. In the class's own team the developer has push rights, the member
# only reads repositories; administrator owns the team.
class RepoSettingsWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:developer) { IntegrationTests::Fixtures.create_user('itest-rsw-dev') }
  shared_fixture(:member)    { IntegrationTests::Fixtures.create_user('itest-rsw-member') }
  shared_fixture(:outsider)  { IntegrationTests::Fixtures.create_user('itest-rsw-outsider') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-repo-settings-web', members: { developer => TeamRole::DEVELOPER, member => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'repo-settings-web', user: administrator)
  end

  def settings_path(action) = "/#{repo.path_with_namespace}/settings/#{action}"

  def test_default_branch_update_survives_git_head_discovery
    sign_in administrator
    target = IntegrationTests::Fixtures.create_repo(team, path: 'default-branch-settings', user: administrator)
    branch = 'feature/new-default'
    IntegrationTests::Fixtures.branch(target, name: branch)
    path = "/#{target.path_with_namespace}/settings/basic"

    patch path, params: { repo: { default_branch: branch } }
    assert_redirected_to path
    assert_equal branch, target.repository.raw_repository.default_branch
    assert_equal branch, target.reload.discover_default_branch
    assert_equal branch, target.reload.stored_default_branch

    patch path, params: { repo: { default_branch: 'missing-branch' } }
    assert_response :unprocessable_entity
    assert_equal branch, target.reload.stored_default_branch
    assert_equal branch, target.repository.raw_repository.default_branch
  end

  def check_path(namespace, path)
    get '/repos/check_path', params: { namespace_path: namespace.complete_path, path: }
    assert_response :success
    response.parsed_body
  end

  def generated_public_key(comment)
    Dir.mktmpdir('gitskiff-itest-deploy-key-') do |dir|
      private_key = File.join(dir, 'id_ed25519')
      _out, err, status = Open3.capture3('ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', comment, '-f', private_key)
      raise "ssh-keygen failed: #{err}" unless status.success?

      File.read("#{private_key}.pub").strip
    end
  end

  # --- create-repo form ----------------------------------------------------------

  def test_check_path_rejects_workspace_and_team_route_names
    sign_in administrator

    %w[activities code_activity kb knowledge_base members pull_requests repos settings
       sprint_tickets sprints tickets trends workspaces].each do |path|
      assert_equal({ 'available' => false, 'message' => "'#{path}' is a reserved name and cannot be used" },
                   check_path(team.namespace, path))
    end
  end

  def test_check_path_reports_free_taken_and_blank_paths
    sign_in administrator
    namespace = team.namespace

    assert_equal true, check_path(namespace, "itest-free-#{SecureRandom.hex(3)}")['available']
    assert_equal({ 'available' => false, 'message' => I18n.t('repos.new.path_taken') }, check_path(namespace, repo.path))
    assert_equal({ 'available' => false, 'message' => I18n.t('repos.new.path_blank') }, check_path(namespace, ' '))
    assert_equal({ 'available' => false, 'message' => Gitskiff::PathRegex::REPO_PATH_FORMAT_MESSAGE },
                 check_path(namespace, 'bad path!'), 'the form reports what the create would reject')

    get '/repos/check_path', params: { namespace_path: 'no-such-namespace-itest', path: 'x' }
    assert_equal I18n.t('repos.new.namespace_not_found'), response.parsed_body['message']

    sign_in member
    assert_equal({ 'available' => false, 'message' => I18n.t('repos.errors.no_create_permission') },
                 check_path(namespace, "itest-free-#{SecureRandom.hex(3)}"))
  end

  def test_create_a_personal_repo_with_a_readme_through_the_form
    owner = IntegrationTests::Fixtures.create_user('itest-rsw-owner')
    sign_in owner
    get '/repos/new'
    assert_response :success

    path = "itest-form-#{SecureRandom.hex(3)}"
    post '/repos', params: { repo: { path:, namespace_path: owner.namespace.complete_path, visibility: 'private' },
                             readme: '1' }
    created = Repo.find_by!(namespace_id: owner.namespace.id, path:)
    assert_redirected_to "/#{created.path_with_namespace}"
    assert_equal path, created.name, 'a blank name falls back to the path'
    assert created.visibility_private?
    assert created.repository.find_branch(created.default_branch), 'the README init commits the default branch'
    assert created.repository.blob_at(created.default_branch, 'README.md')

    post '/repos', params: { repo: { path:, namespace_path: owner.namespace.complete_path, visibility: 'private' } }
    assert_response :unprocessable_entity, 'the same path cannot be taken twice'
    assert_equal 1, Repo.where(namespace_id: owner.namespace.id, path:).count

    post '/repos', params: { repo: { path: 'bad path!', namespace_path: owner.namespace.complete_path } }
    assert_response :unprocessable_entity
    refute Repo.exists?(namespace_id: owner.namespace.id, path: 'bad path!')
  end

  # Repos::GitignoreOptionsService lists vendor/gitignore/*.gitignore (plus
  # Global/*); the create form passes the chosen name back as `ignore`.
  def test_create_a_repo_with_a_gitignore_template
    assert_includes Repos::GitignoreOptionsService.call, 'Ruby'

    owner = IntegrationTests::Fixtures.create_user('itest-rsw-gitignore')
    sign_in owner

    path = "itest-gitignore-#{SecureRandom.hex(3)}"
    post '/repos', params: { repo: { path:, namespace_path: owner.namespace.complete_path, visibility: 'private' },
                             ignore: 'Ruby' }
    created = Repo.find_by!(namespace_id: owner.namespace.id, path:)
    assert_redirected_to "/#{created.path_with_namespace}"

    gitignore = created.repository.blob_at(created.default_branch, '.gitignore')
    assert gitignore, 'the selected .gitignore template is committed'
    assert_includes gitignore.data, '*.gem', 'the Ruby.gitignore template content is used'
  end

  def test_create_a_team_repo_needs_create_rights_in_the_team
    path = "itest-team-form-#{SecureRandom.hex(3)}"
    params = { repo: { path:, namespace_path: team.namespace.complete_path, visibility: 'private' }, readme: '1' }

    sign_in member
    post('/repos', params:)
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.errors.no_create_permission'), flash[:alert]
    refute Repo.exists?(namespace_id: team.namespace.id, path:)

    sign_in administrator
    get '/repos/new', params: { namespace_path: team.namespace.complete_path }
    assert_response :success
    post('/repos', params:)
    created = Repo.find_by!(namespace_id: team.namespace.id, path:)
    assert_redirected_to "/#{created.path_with_namespace}"
    assert_equal team.id, created.team_id
    assert created.repository.blob_at(created.default_branch, 'README.md')
  end

  # --- members --------------------------------------------------------------------

  def test_admin_adds_and_removes_repo_members
    sign_in administrator
    get settings_path('members')
    assert_response :success

    get settings_path('member_candidates'), params: { access_level: 'developer', q: outsider.username }
    assert_response :success
    assert_equal [ outsider.id ], response.parsed_body['items'].map { |item| item['id'] }

    post settings_path('members'), params: { user_ids: outsider.id.to_s, repo_member: { access_level: 'developer' } }
    assert_redirected_to settings_path('members')
    assert_equal I18n.t('repos.settings.members.save_success'), flash[:notice]
    added = repo.repo_members.find_by!(user_id: outsider.id)
    assert added.level_developer?
    assert_equal administrator.id, added.invited_by_id

    get settings_path('member_candidates'), params: { access_level: 'developer', q: outsider.username }
    assert_empty response.parsed_body['items'], 'existing members are no longer offered at their own level'

    # A higher level offers the member again: adding them again with it
    # raises them instead of failing on the taken membership
    get settings_path('member_candidates'), params: { access_level: 'maintainer', q: outsider.username }
    assert_equal [ outsider.id ], response.parsed_body['items'].map { |item| item['id'] }

    post settings_path('members'), params: { user_ids: outsider.id.to_s, repo_member: { access_level: 'maintainer' } }
    assert_redirected_to settings_path('members')
    assert_equal I18n.t('repos.settings.members.save_success'), flash[:notice]
    assert added.reload.level_maintainer?, 're-adding the member raises them'
    assert_equal administrator.id, added.invited_by_id, 'the original grantor stays recorded'
    assert_equal RepoMember::MAINTAINER, outsider.reload.repo_access_level(repo)

    get settings_path('member_candidates'), params: { access_level: 'maintainer', q: outsider.username }
    assert_empty response.parsed_body['items'], 'and they are no longer offered at that level'

    get settings_path('members')
    assert_includes response.body, outsider.username

    post settings_path('members'), params: { user_ids: '0', repo_member: { access_level: 'developer' } }
    assert_redirected_to settings_path('members')
    assert_equal I18n.t('repos.settings.members.user_not_found'), flash[:alert]

    delete settings_path("members/#{added.id}")
    assert_redirected_to settings_path('members')
    assert_equal I18n.t('repos.settings.members.remove_success'), flash[:notice]
    refute RepoMember.exists?(added.id)
  end

  def test_member_grant_covered_by_the_team_role_is_rejected
    sign_in administrator
    post settings_path('members'), params: { user_ids: developer.id.to_s, repo_member: { access_level: 'reader' } }
    assert_redirected_to settings_path('members')
    assert_match developer.username, flash[:alert]
    refute repo.repo_members.exists?(user_id: developer.id)
  end

  # The members page is how a team member gets more than their team role
  # gives on one repository: the developer (Repo Developer through the team
  # role) is offered for Repo Maintainer on a repository of their own, and
  # the grant is the level they act by there from then on
  def test_adding_a_team_member_with_a_higher_role_raises_them
    target = IntegrationTests::Fixtures.create_repo(team, path: 'repo-settings-raise', user: administrator)
    settings = "/#{target.path_with_namespace}/settings"
    sign_in administrator
    assert_equal RepoMember::DEVELOPER, developer.repo_access_level(target)

    get "#{settings}/member_candidates", params: { access_level: 'maintainer', q: developer.username }
    assert_equal [ developer.id ], response.parsed_body['items'].map { |item| item['id'] }

    post "#{settings}/members", params: { user_ids: developer.id.to_s, repo_member: { access_level: 'maintainer' } }
    assert_redirected_to "#{settings}/members"
    assert_equal I18n.t('repos.settings.members.save_success'), flash[:notice]
    assert target.repo_members.find_by!(user_id: developer.id).level_maintainer?
    # A fresh instance: User#repo_access_level memoizes the level per instance
    assert_equal RepoMember::MAINTAINER, User.find(developer.id).repo_access_level(target),
                 'the higher of team role and grant'
  end

  # A grant the team role catches up with afterwards stays, without effect:
  # the members page marks it as covered by the team role
  def test_a_grant_covered_by_a_later_team_role_is_marked
    raised = IntegrationTests::Fixtures.create_user('itest-rsw-covered')
    covered_team = IntegrationTests::Fixtures.create_team('itest-rsw-covered', members: { raised => TeamRole::DEVELOPER })
    target = IntegrationTests::Fixtures.create_repo(covered_team, path: 'repo-settings-covered', user: administrator)
    target.repo_members.create!(user: raised, access_level: :maintainer, invited_by: administrator)
    members_page = "/#{target.path_with_namespace}/settings/members"
    sign_in administrator

    get members_page
    assert_select '[data-covered-by-team-role]', count: 0, message: 'a raising grant is in effect'

    maintainer = covered_team.available_roles.find_by!(ident: TeamRole::MAINTAINER)
    covered_team.member(raised).update!(role_id: maintainer.id)
    get members_page
    assert_select '[data-covered-by-team-role]', count: 1
    assert_includes response.body, I18n.t('repos.settings.members.covered_by_team_role')
  end

  # The repository roles reference lives in the user manual: the five
  # repository roles as columns (No access is no role and has no column),
  # the reading notes in one banner above the table, one cell per role in
  # every row
  def test_the_manual_lists_the_five_repository_roles
    sign_in developer
    get "/manual/repo_roles"
    assert_response :success

    headers = css_select('table thead th').map { |th| th.text.strip }.drop(1)
    assert_equal RepoRoleMatrix.columns.map { |key, _| I18n.t("repos.settings.members.access_levels.#{key}") }, headers
    refute_includes headers, I18n.t('repos.settings.members.access_levels.none')
    assert_includes response.body, I18n.t('manuals.repo_roles.matrix.banner.public_repo')
    assert_includes response.body, I18n.t('manuals.repo_roles.matrix.groups.tickets')
    css_select('table tbody tr').reject { |tr| tr.at_css('th[scope="rowgroup"]') }.each do |tr|
      assert_equal 5, tr.css('td').size
    end
    assert_select '[data-highlight-role]', count: 0

    get "/manual"
    assert_response :success, 'the first page is the landing page'
    get "/manual/no-such-page"
    assert_response :not_found

    get "/manual/repo_roles", params: { repo: 'personal', role: 'developer' }
    assert_includes response.body, I18n.t('manuals.repo_roles.matrix.groups.issues')
    assert_select '[data-highlight-role]', count: 1
  end

  # The header shows the viewer's role on the repository beside its
  # visibility, linking to the manual's roles page with that role (new tab)
  def test_the_header_shows_the_viewers_role
    manual = ->(query) { "/manual/repo_roles?#{query}" }

    sign_in developer
    get "/#{repo.path_with_namespace}"
    assert_response :success
    assert_select "a[data-header-repo-role='developer'][target='_blank'][href=?]", manual.('role=developer'), count: 1
    assert_includes response.body, I18n.t('repos.settings.members.access_levels.developer')

    personal = IntegrationTests::Fixtures.create_repo(developer, path: 'repo-settings-header-role', user: developer)
    get "/#{personal.path_with_namespace}"
    assert_select "a[data-header-repo-role='owner'][href=?]", manual.('repo=personal&role=owner'), count: 1

    public_repo = IntegrationTests::Fixtures.create_repo(team, path: 'repo-settings-header-public', visibility: 'public', user: administrator)
    sign_in outsider
    get "/#{public_repo.path_with_namespace}"
    assert_select "a[data-header-repo-role='reader']", 1, 'a stranger reads a public repository as a Viewer'
  end

  # The old settings URL sends whoever reads the repository to the manual,
  # with the repository's kind and their own role there
  def test_the_old_roles_url_redirects_to_the_manual
    sign_in developer
    get settings_path('members/roles')
    assert_redirected_to "/manual/repo_roles?role=developer"

    personal = IntegrationTests::Fixtures.create_repo(developer, path: 'repo-settings-roles-personal', user: developer)
    get "/#{personal.path_with_namespace}/settings/members/roles"
    assert_redirected_to "/manual/repo_roles?repo=personal&role=owner"
  end

  # Granting RepoMember::OWNER is owner-only (RepoMemberPolicy#create! ->
  # grant_ownership?); an admin-level member manages members up to
  # maintainer (within_grant_ceiling?) but does not hand out ownership.
  # Personal repos sidestep the team-gating on the settings pages, so the
  # creator (auto-enrolled as RepoMember::OWNER) and a merely-admin member
  # can be told apart cleanly.
  def test_granting_the_owner_level_is_owner_only
    owner = IntegrationTests::Fixtures.create_user('itest-rsw-owner-grant')
    admin_member = IntegrationTests::Fixtures.create_user('itest-rsw-admin-grant')
    maintainer_target = IntegrationTests::Fixtures.create_user('itest-rsw-maintainer-target')
    denied_target = IntegrationTests::Fixtures.create_user('itest-rsw-owner-denied')
    granted_target = IntegrationTests::Fixtures.create_user('itest-rsw-owner-granted')
    personal = IntegrationTests::Fixtures.create_repo(owner, path: 'repo-settings-owner-grant', user: owner)
    members_path = "/#{personal.path_with_namespace}/settings/members"

    assert personal.repo_members.find_by(user_id: owner.id)&.level_owner?, 'the creator is auto-enrolled as owner'

    sign_in owner
    post members_path, params: { user_ids: admin_member.id.to_s, repo_member: { access_level: 'admin' } }
    assert_redirected_to members_path
    assert personal.repo_members.find_by!(user_id: admin_member.id).level_admin?

    sign_in admin_member
    get members_path
    assert_response :success, 'admin-level access reaches the members settings page'

    post members_path, params: { user_ids: maintainer_target.id.to_s, repo_member: { access_level: 'maintainer' } }
    assert_redirected_to members_path
    assert personal.repo_members.find_by!(user_id: maintainer_target.id).level_maintainer?,
           'an admin can grant up to maintainer'

    post members_path, params: { user_ids: maintainer_target.id.to_s, repo_member: { access_level: 'admin' } }
    assert_response :forbidden, 'an admin-level member cannot raise anybody to admin either'
    assert personal.repo_members.find_by!(user_id: maintainer_target.id).level_maintainer?

    post members_path, params: { user_ids: denied_target.id.to_s, repo_member: { access_level: 'owner' } }
    assert_response :forbidden, 'an admin-level member cannot hand out ownership'
    refute personal.repo_members.exists?(user_id: denied_target.id)

    sign_in owner
    post members_path, params: { user_ids: granted_target.id.to_s, repo_member: { access_level: 'owner' } }
    assert_redirected_to members_path
    assert_equal I18n.t('repos.settings.members.save_success'), flash[:notice]
    assert personal.repo_members.find_by!(user_id: granted_target.id).level_owner?, 'the actual owner may grant ownership'
  end

  def test_repo_members_pages_need_repo_admin
    sign_in developer
    get settings_path('members')
    assert_response :forbidden

    post settings_path('members'), params: { user_ids: outsider.id.to_s, repo_member: { access_level: 'reader' } }
    assert_response :forbidden
    refute repo.repo_members.exists?(user_id: outsider.id)

    granted = repo.repo_members.create!(user: outsider, access_level: :reader, invited_by: administrator)
    delete settings_path("members/#{granted.id}")
    assert_response :forbidden
    assert RepoMember.exists?(granted.id)
  ensure
    granted&.destroy
  end

  # --- deploy keys ----------------------------------------------------------------

  def test_admin_adds_toggles_and_removes_a_deploy_key
    sign_in administrator
    get settings_path('deploy_keys')
    assert_response :success

    key = generated_public_key('itest-rsw-deploy')
    post settings_path('deploy_keys'), params: { deploy_key: { title: 'itest deploy key', key:, enabled: '1' } }
    assert_response :success
    item = response.parsed_body.fetch('item')
    ref = repo.repo_key_refs.find(item['id'])
    assert_equal [ 'itest deploy key', true ], [ item['title'], item['enabled'] ]
    assert_equal key, ref.deploy_key.key
    assert_match(/\ASHA256:/, item['fingerprint'])

    get settings_path('deploy_keys')
    assert_includes response.body, 'itest deploy key'

    post settings_path('deploy_keys'), params: { deploy_key: { title: 'again', key:, enabled: '1' } }
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.settings.deploy_keys.errors.duplicate'), response.parsed_body['error']

    post settings_path('deploy_keys'), params: { deploy_key: { title: 'broken', key: 'ssh-ed25519 not-a-key', enabled: '1' } }
    assert_response :unprocessable_entity
    refute response.parsed_body['ok']

    patch settings_path("deploy_keys/#{ref.id}/toggle_enabled")
    assert_equal({ 'ok' => true, 'enabled' => false }, response.parsed_body)
    refute ref.reload.enabled

    delete settings_path("deploy_keys/#{ref.id}")
    assert_equal({ 'ok' => true }, response.parsed_body)
    refute RepoKeyRef.exists?(ref.id)
    assert_not DeployKey.exists?(ref.deploy_key_id), 'the last ref going drops the key row itself'

    delete settings_path("deploy_keys/#{ref.id}")
    assert_response :not_found
  end

  def test_an_existing_deploy_key_is_shared_between_repos
    other = IntegrationTests::Fixtures.create_repo(team, path: 'repo-settings-web-other', user: administrator)
    key = generated_public_key('itest-rsw-shared')
    sign_in administrator
    post settings_path('deploy_keys'), params: { deploy_key: { title: 'shared', key:, enabled: '1' } }
    assert_response :success
    post "/#{other.path_with_namespace}/settings/deploy_keys", params: { deploy_key: { title: 'ignored', key:, enabled: '0' } }
    assert_response :success

    assert_equal 1, DeployKey.where(key:).count, 'the second repo reuses the stored key'
    assert_equal repo.repo_key_refs.last.deploy_key_id, other.repo_key_refs.sole.deploy_key_id
    refute other.repo_key_refs.sole.enabled

    # Removing the key from one repo keeps the shared row; removing it from
    # the last repo drops it.
    deploy_key_id = repo.repo_key_refs.sole.deploy_key_id
    delete settings_path("deploy_keys/#{repo.repo_key_refs.sole.id}")
    assert_equal({ 'ok' => true }, response.parsed_body)
    assert DeployKey.exists?(deploy_key_id), 'still referenced by the other repo'
    delete "/#{other.path_with_namespace}/settings/deploy_keys/#{other.repo_key_refs.sole.id}"
    assert_equal({ 'ok' => true }, response.parsed_body)
    assert_not DeployKey.exists?(deploy_key_id), 'no refs left — the key row goes too'
  end

  def test_deploy_key_pages_need_repo_admin
    sign_in developer
    get settings_path('deploy_keys')
    assert_response :forbidden

    post settings_path('deploy_keys'), params: { deploy_key: { title: 'denied', key: generated_public_key('itest-rsw-denied') } }
    assert_response :forbidden
    refute DeployKey.exists?(title: 'denied')
  end
end
