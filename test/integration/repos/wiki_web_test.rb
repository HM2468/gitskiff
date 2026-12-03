# frozen_string_literal: true

require_relative '../../test_helper'

# The repo wiki Web pages: page tree, show / history, create, update (with
# the stale-update conflict) and delete. In the demo team carol is a
# developer (Repo Developer: creates pages, edits the pages she created),
# dave a member (Repo Viewer: reads only), eve a maintainer (Repo
# Maintainer: edits and deletes every page), jenkins a contractor — no
# repository member, refused like outsider, who is no team member at all.
class RepoWikiWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(demo_team, path: 'repo-wiki-web', user: alice)
  end
  # A page every case can read; write cases only touch pages they create
  shared_fixture(:home) do
    IntegrationTests::Fixtures.wiki_page(repo, title: "itest-home-#{SecureRandom.hex(3)}", content: 'itest wiki home')
  end

  def base = "/#{repo.path_with_namespace}"
  def outsider = @outsider ||= IntegrationTests::Fixtures.create_user('itest-wiki-outsider')

  def page_content(node) = Repos::Wikis::WikiService.new(nil, carol, repo.reload.wiki_space, {})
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
    sign_in dave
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

  # A contractor holds no repository role, exactly like a stranger
  def test_non_members_cannot_read_a_private_wiki
    home
    [ jenkins, outsider ].each do |user|
      sign_in user
      get "#{base}/wiki/pages/#{home.id}"
      assert_includes [ 403, 404 ], response.status, "#{user.username}: the private repo wiki is hidden"
      refute_includes response.body, 'itest wiki home'
      sign_out user
    end
  end

  # --- writes ------------------------------------------------------------

  # POST /wiki/init (Repos::Wikis::InitService#init_wiki) is the explicit
  # "initialize the wiki" entry point: WikiSpace + bare git repo + Home.md,
  # on a repo that has never had a wiki page.
  def test_init_creates_the_wiki_space_and_home_page
    fresh = IntegrationTests::Fixtures.create_repo(demo_team, path: "repo-wiki-web-init-#{SecureRandom.hex(3)}",
                                                          user: alice)
    assert_nil fresh.wiki_space
    fresh_base = "/#{fresh.path_with_namespace}"

    sign_in carol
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
    sign_in carol
    node = create_page(content: 'itest version one')

    put "#{base}/wiki/pages/#{node.id}", params: {
      wiki: { new_title: node.name, content: 'itest version two', last_edit_time: node.last_updated_at.iso8601 }
    }
    assert_redirected_to "#{base}/wiki/pages/#{node.id}"

    history = Repos::Wikis::WikiService.new(nil, carol, repo.reload.wiki_space, {})
                                        .history_result(node.reload, page_num: 1, per_page: PageSizes::PAGE_SIZE_LG)
    original_sha = history[:commits].last.id

    get "#{base}/wiki/pages/#{node.id}/history/#{original_sha}"
    assert_response :success
    assert_includes response.body, 'itest version one'
    refute_includes response.body, 'itest version two'
  end

  def test_create_update_and_delete_a_page
    home
    sign_in carol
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
    sign_in carol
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

  # Repo Viewer writes nothing — neither dave (a member) nor an outsider
  # holding an explicit Viewer grant; Repo Developer (carol) creates pages and
  # edits the ones she created, but a page created by somebody else is edited
  # and deleted by Repo Maintainer and above only
  def test_viewers_write_nothing_and_developers_edit_only_their_own_pages
    home
    other = IntegrationTests::Fixtures.wiki_page(repo, title: "itest-other-#{SecureRandom.hex(3)}",
                                                 content: 'itest other page', user: alice)
    viewer_grant = IntegrationTests::Fixtures.create_user('itest-wiki-viewer-grant')
    repo.repo_members.create!(user: viewer_grant, access_level: :reader, invited_by: administrator)

    [ dave, viewer_grant ].each do |reader|
      sign_in reader
      get "#{base}/wiki/new"
      assert_redirected_to "#{base}/wiki"
      assert_equal I18n.t('wikis.errors.no_permission'), flash[:alert], "#{reader.username}: new page"

      assert_no_difference -> { repo.wiki_space.wiki_nodes.count } do
        post "#{base}/wiki/pages", params: { title: 'itest-reader', content: 'x' }
      end
      assert_redirected_to "#{base}/wiki"
      assert_wiki_write_refused(home, reader)
      sign_out reader
    end

    sign_in carol
    create_page
    assert_wiki_write_refused(other, carol) # a page created by somebody else

    sign_in eve
    put "#{base}/wiki/pages/#{home.id}",
        params: { wiki: { new_title: home.name, content: 'itest maintainer edit',
                          last_edit_time: home.reload.last_updated_at.iso8601 } }
    assert_redirected_to "#{base}/wiki/pages/#{home.id}"
    assert_includes page_content(home), 'itest maintainer edit'

    delete "#{base}/wiki/pages/#{other.id}"
    assert_redirected_to "#{base}/wiki"
    assert_equal I18n.t('wikis.delete_success'), flash[:notice]
    refute WikiNode.exists?(other.id)
  end

  # Editing and deleting the page are refused for the signed-in user: back to
  # the wiki with the no-permission flash, the page untouched
  def assert_wiki_write_refused(node, user)
    put "#{base}/wiki/pages/#{node.id}", params: { wiki: { new_title: node.name, content: 'itest refused' } }
    assert_redirected_to "#{base}/wiki", "#{user.username}: edit"
    assert_equal I18n.t('wikis.errors.no_permission'), flash[:alert], "#{user.username}: edit"

    delete "#{base}/wiki/pages/#{node.id}"
    assert_redirected_to "#{base}/wiki", "#{user.username}: delete"
    assert_equal I18n.t('wikis.errors.no_permission'), flash[:alert], "#{user.username}: delete"
    assert WikiNode.exists?(node.id)
    refute_includes page_content(node), 'itest refused'
  end

  # A contractor holds no repository role: every wiki page, read or write,
  # is refused like for a stranger
  def test_a_contractor_is_refused_every_wiki_page
    original_name = home.name
    original_content = page_content(home)
    sign_in jenkins

    assert_no_difference -> { repo.wiki_space.wiki_nodes.count } do
      get "#{base}/wiki/new"
      assert_includes [ 403, 404 ], response.status
      post "#{base}/wiki/pages", params: { title: 'itest-jenkins', content: 'x' }
      assert_includes [ 403, 404 ], response.status
    end
    put "#{base}/wiki/pages/#{home.id}", params: { wiki: { new_title: 'itest-jenkins', content: 'jenkins' } }
    assert_includes [ 403, 404 ], response.status
    delete "#{base}/wiki/pages/#{home.id}"
    assert_includes [ 403, 404 ], response.status
    assert_equal original_name, home.reload.name
    assert_equal original_content, page_content(home)
  end
end
