# frozen_string_literal: true

require_relative '../../test_helper'

# The repo wiki Web pages: page tree, show / history, create, update (with
# the stale-update conflict) and delete. In the team alice is a developer
# and bob a member (both write the wiki: members get document write access),
# carol a contractor (reads it); outsider is no member at all.
class RepoWikiWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-wiki-web', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER, carol => TeamRole::CONTRACTOR }
    )
  end
  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(team, path: 'repo-wiki-web', user: administrator) }
  # A page every case can read; write cases only touch pages they create
  shared_fixture(:home) do
    IntegrationTests::Fixtures.wiki_page(repo, title: "itest-home-#{SecureRandom.hex(3)}", content: 'itest wiki home')
  end

  def base = "/#{repo.path_with_namespace}"
  def outsider = @outsider ||= IntegrationTests::Fixtures.create_user('itest-wiki-outsider')

  def page_content(node) = Repos::Wikis::WikiService.new(nil, alice, repo.reload.wiki_space, {})
                                                    .page_result(WikiNode.find(node.id))[:rendered].to_s

  # Creates a page through the Web form and returns its node
  def create_page(title = "itest-page-#{SecureRandom.hex(3)}", content: 'itest first draft')
    post "#{base}/wiki/pages", params: { title:, content:, wiki: { message: "itest: add #{title}" } }
    assert_response :redirect
    assert_equal I18n.t('wikis.create_success'), flash[:notice]
    repo.reload.wiki_space.wiki_nodes.find(response.location[%r{/wiki/pages/(\d+)}, 1])
  end

  # --- reads -------------------------------------------------------------

  def test_members_read_the_page_tree_and_pages
    home
    sign_in carol
    get "#{base}/wiki"
    assert_response :success
    assert_includes response.body, home.name, 'the tree lists the page'

    get "#{base}/wiki/pages/#{home.id}"
    assert_response :success
    assert_includes response.body, 'itest wiki home'

    get "#{base}/wiki/pages/#{home.id}/history"
    assert_response :success

    # Title matches are filtered client-side in the sidebar tree; the
    # endpoint only streams the extra path matches, or "no results"
    get "#{base}/wiki/search", params: { q: home.name }
    assert_response :success
    assert_select 'turbo-stream[target=wiki-sidebar-results]'
    refute_includes response.body, I18n.t('wikis.sidebar.no_results')
    get "#{base}/wiki/search", params: { q: 'itest-no-such-page' }
    assert_includes response.body, I18n.t('wikis.sidebar.no_results')
  end

  def test_non_members_cannot_read_a_private_wiki
    home
    sign_in outsider
    get "#{base}/wiki/pages/#{home.id}"
    assert_includes [ 403, 404 ], response.status
    refute_includes response.body, 'itest wiki home'
  end

  # --- writes ------------------------------------------------------------

  # POST /wiki/init (Repos::Wikis::InitService#init_wiki) is the explicit
  # "initialize the wiki" entry point: WikiSpace + bare git repo + Home.md,
  # on a repo that has never had a wiki page.
  def test_init_creates_the_wiki_space_and_home_page
    fresh = IntegrationTests::Fixtures.create_repo(team, path: "repo-wiki-web-init-#{SecureRandom.hex(3)}",
                                                          user: administrator)
    assert_nil fresh.wiki_space
    fresh_base = "/#{fresh.path_with_namespace}"

    sign_in alice
    post "#{fresh_base}/wiki/init"
    assert_redirected_to "#{fresh_base}/wiki"
    assert_equal I18n.t('wikis.init_success'), flash[:notice]

    wiki_space = fresh.reload.wiki_space
    assert wiki_space, 'init creates the WikiSpace record'
    assert wiki_space.wiki.exists?, 'init creates the git repo'

    get "#{fresh_base}/wiki"
    assert_response :success
  end

  def test_view_a_specific_page_version
    home
    sign_in alice
    node = create_page(content: 'itest version one')

    put "#{base}/wiki/pages/#{node.id}", params: {
      wiki: { new_title: node.name, content: 'itest version two', last_edit_time: node.last_updated_at.iso8601 }
    }
    assert_redirected_to "#{base}/wiki/pages/#{node.id}"

    history = Repos::Wikis::WikiService.new(nil, alice, repo.reload.wiki_space, {})
                                        .history_result(node.reload, page_num: 1, per_page: PageSizes::PAGE_SIZE_LG)
    original_sha = history[:commits].last.id

    get "#{base}/wiki/pages/#{node.id}/history/#{original_sha}"
    assert_response :success
    assert_includes response.body, 'itest version one'
    refute_includes response.body, 'itest version two'
  end

  # require_wiki_enabled! guards init/new_page/create/edit/update/delete_page
  # only — reads stay available so history and search keep working on a repo
  # whose wiki tab is turned off.
  def test_write_actions_are_refused_when_the_wiki_is_disabled
    disabled = IntegrationTests::Fixtures.create_repo(team, path: "repo-wiki-web-disabled-#{SecureRandom.hex(3)}",
                                                              user: administrator)
    node = IntegrationTests::Fixtures.wiki_page(disabled, title: "itest-disabled-#{SecureRandom.hex(3)}",
                                                           content: 'itest disabled wiki')
    dbase = "/#{disabled.path_with_namespace}"

    sign_in administrator
    patch "#{dbase}/settings/features", params: { repo: { wiki_enabled: '0' } }, as: :json
    assert_response :success
    refute disabled.reload.wiki_enabled?

    sign_in alice
    get "#{dbase}/wiki/new"
    assert_redirected_to "#{dbase}/wiki"
    assert_equal I18n.t('repos.feature_disabled.wiki'), flash[:alert]

    assert_no_difference -> { disabled.wiki_space.wiki_nodes.count } do
      post "#{dbase}/wiki/pages", params: { title: 'itest-disabled-page', content: 'x' }
    end
    assert_redirected_to "#{dbase}/wiki"

    put "#{dbase}/wiki/pages/#{node.id}", params: { wiki: { new_title: node.name, content: 'itest edited' } }
    assert_redirected_to "#{dbase}/wiki"
    rendered = Repos::Wikis::WikiService.new(nil, alice, disabled.reload.wiki_space, {})
                                        .page_result(node.reload)[:rendered].to_s
    assert_includes rendered, 'itest disabled wiki'

    delete "#{dbase}/wiki/pages/#{node.id}"
    assert_redirected_to "#{dbase}/wiki"
    assert WikiNode.exists?(node.id), 'the disabled check runs before the delete service'

    # Reading the wiki is unaffected by the toggle
    get "#{dbase}/wiki"
    assert_response :success
    get "#{dbase}/wiki/pages/#{node.id}"
    assert_response :success
    assert_includes response.body, 'itest disabled wiki'
  end

  def test_create_update_and_delete_a_page
    home
    sign_in alice
    get "#{base}/wiki/new"
    assert_response :success

    node = create_page(content: 'itest first draft')
    assert_includes page_content(node), 'itest first draft'

    get "#{base}/wiki/pages/#{node.id}/edit"
    assert_response :success

    renamed = "#{node.name}-renamed"
    put "#{base}/wiki/pages/#{node.id}", params: {
      wiki: { new_title: renamed, content: 'itest second draft', message: 'itest: edit',
              last_edit_time: node.last_updated_at.iso8601 }
    }
    assert_redirected_to "#{base}/wiki/pages/#{node.id}"
    assert_equal I18n.t('wikis.update_success'), flash[:notice]
    assert_equal renamed, node.reload.name
    assert_includes page_content(node), 'itest second draft'

    delete "#{base}/wiki/pages/#{node.id}"
    assert_redirected_to "#{base}/wiki"
    assert_equal I18n.t('wikis.delete_success'), flash[:notice]
    refute WikiNode.exists?(node.id)
  end

  def test_stale_update_conflicts
    home
    sign_in alice
    node = create_page(content: 'itest base')
    stale = (node.last_updated_at - 3600).iso8601

    put "#{base}/wiki/pages/#{node.id}", params: {
      wiki: { new_title: node.name, content: 'itest stale edit', last_edit_time: stale }
    }
    assert_response :unprocessable_entity
    assert_equal 'There was a conflict in the document during commit', flash[:alert]
    assert_includes page_content(node), 'itest base'

    put "#{base}/wiki/pages/#{node.id}", params: {
      wiki: { new_title: node.name, content: 'itest forced edit', last_edit_time: stale, force: 1 }
    }
    assert_redirected_to "#{base}/wiki/pages/#{node.id}", 'force overrides the conflict'
    assert_includes page_content(node), 'itest forced edit'
  end

  def test_members_write_and_readers_cannot
    home
    sign_in bob
    create_page

    sign_in carol
    get "#{base}/wiki/new"
    assert_redirected_to "#{base}/wiki"
    assert_equal I18n.t('wikis.errors.no_permission'), flash[:alert]

    assert_no_difference -> { repo.wiki_space.wiki_nodes.count } do
      post "#{base}/wiki/pages", params: { title: 'itest-carol', content: 'x' }
    end
    assert_redirected_to "#{base}/wiki"

    put "#{base}/wiki/pages/#{home.id}", params: { wiki: { new_title: 'itest-carol', content: 'carol' } }
    assert_redirected_to "#{base}/wiki"
    delete "#{base}/wiki/pages/#{home.id}"
    assert_redirected_to "#{base}/wiki"
    assert_equal home.name, home.reload.name
    assert_includes page_content(home), 'itest wiki home'
  end
end
