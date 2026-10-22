# frozen_string_literal: true

require_relative '../../test_helper'

# Web pull request pages: the repo PR list (state tabs, filters, search,
# sort) and the Web forms behind create / edit / close / reopen / draft /
# labels. In the team alice is a developer (opens PRs), bob a member (reader
# only); administrator owns the team and so administers the repo.
class PullRequestWebPagesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-pages', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'pr-web-pages', user: administrator)
  end

  def base = "/#{repo.path_with_namespace}"
  def pr_path(pull) = "#{base}/pull/#{pull.iid}"
  def new_label = team.labels.create!(name: "itest-#{SecureRandom.hex(3)}", color: '2B6CB0')

  # A branch carrying one commit the default branch lacks
  def source_branch
    name = "itest-pr-page-#{SecureRandom.hex(3)}"
    IntegrationTests::Fixtures.commit(repo, branch: name, user: alice, message: "itest: #{name}",
                                            files: [ { method: 'add', path: "itest/#{name}.md", content: "#{name}\n" } ])
    name
  end

  # Titles in the order the list rendered them
  def listed(*titles)
    body = response.body
    titles.select { |t| body.include?(t) }.sort_by { |t| body.index(t) }
  end

  # --- list ------------------------------------------------------------------------

  def test_list_tabs_filters_search_and_sort
    tag = SecureRandom.hex(3)
    old = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: "itest list #{tag} old")
    mine = IntegrationTests::Fixtures.pull_request(repo, user: administrator, title: "itest list #{tag} admin")
    closed = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: "itest list #{tag} closed")
    closed.close!
    label = new_label
    # A fresh record: the one CreateService returned keeps skip_labels set
    Repos::PullRequests::UpdateService.new(repo, alice, { label_ids: [ label.id ] }).call(PullRequest.find(old.id))
    assert_equal [ label.id ], old.labels.reload.map(&:id)
    old.update_column(:updated_at, 1.minute.from_now)
    titles = [ old, mine, closed ].map(&:title)

    sign_in administrator
    get "#{base}/pulls", params: { search: tag }
    assert_response :success
    assert_equal [ mine.title, old.title ], listed(*titles), 'open tab, newest first by default'
    assert_includes response.body, I18n.t('repos.pull_requests.index.open_count', count: 2)
    assert_includes response.body, I18n.t('repos.pull_requests.index.closed_count', count: 1)

    get "#{base}/pulls", params: { search: tag, state: 'closed' }
    assert_equal [ closed.title ], listed(*titles)

    get "#{base}/pulls", params: { search: tag, sort: 'oldest_created' }
    assert_equal [ old.title, mine.title ], listed(*titles)

    get "#{base}/pulls", params: { search: tag, sort: 'latest_updated' }
    assert_equal [ old.title, mine.title ], listed(*titles)

    get "#{base}/pulls", params: { search: tag, author_id: administrator.id }
    assert_equal [ mine.title ], listed(*titles)

    get "#{base}/pulls", params: { search: tag, label_ids: label.id }
    assert_equal [ old.title ], listed(*titles)
    assert_includes response.body, I18n.t('repos.pull_requests.index.open_count', count: 1)

    get "#{base}/pulls", params: { search: "#{tag} admin" }
    assert_equal [ mine.title ], listed(*titles)
  end

  def test_list_needs_read_access
    outsider = IntegrationTests::Fixtures.create_user('itest-pr-outsider')
    sign_in outsider
    get "#{base}/pulls"
    assert_response :forbidden
  end

  # --- create ------------------------------------------------------------------------

  def test_create_from_the_web_form
    source = source_branch
    label = new_label

    sign_in alice
    get "#{base}/pull/new", params: { base: repo.default_branch, compare: source }
    assert_response :success

    post "#{base}/pull", params: { pull_request: {
      title: 'itest web create', body: 'itest body', source_branch: source,
      target_branch: repo.default_branch, label_ids: label.id.to_s
    } }
    pull = repo.pull_requests.find_by!(title: 'itest web create')
    assert_redirected_to pr_path(pull)
    assert_equal I18n.t('repos.pull_requests.create.success'), flash[:notice]
    assert_equal [ alice.id, source, 'itest body' ], [ pull.author_id, pull.source_branch, pull.body ]
    assert_equal [ label.id ], pull.labels.map(&:id)

    get pr_path(pull)
    assert_response :success
    assert_includes response.body, 'itest web create'

    post "#{base}/pull", params: { pull_request: {
      title: 'itest web create again', source_branch: source, target_branch: repo.default_branch
    } }
    assert_response :unprocessable_entity, 'a second open PR for the same branches is refused'
    refute repo.pull_requests.exists?(title: 'itest web create again')
  end

  def test_create_sets_the_selected_reviewers
    source = source_branch

    sign_in alice
    post "#{base}/pull", params: { pull_request: {
      title: 'itest web create reviewers', source_branch: source, target_branch: repo.default_branch,
      reviewer_ids: bob.id.to_s
    } }
    pull = repo.pull_requests.find_by!(title: 'itest web create reviewers')
    assert_redirected_to pr_path(pull)
    assert_equal [ bob.id ], pull.reviewer_users.map(&:id)
  end

  # POST /pull/draft caches the in-progress title/body (Rails.cache, keyed by
  # user + repo + branch pair) and the new-PR form restores it on the next
  # GET for the same branch pair.
  def test_draft_autosave_is_restored_on_the_new_form
    source = source_branch

    sign_in alice
    post "#{base}/pull/draft", params: {
      base_branch: repo.default_branch, compare_branch: source,
      title: 'itest draft title', body: 'itest draft body'
    }
    assert_response :no_content

    get "#{base}/pull/new", params: { base: repo.default_branch, compare: source }
    assert_response :success
    assert_select "input[name='pull_request[title]'][value=?]", 'itest draft title'
    assert_includes response.body, 'itest draft body'

    # A different branch pair keeps its own (empty) draft
    other_source = source_branch
    get "#{base}/pull/new", params: { base: repo.default_branch, compare: other_source }
    assert_response :success
    refute_includes response.body, 'itest draft title'
  end

  # Team members may open PRs (the role matrix grants it); people outside
  # the private repo may not
  def test_create_is_refused_without_repo_access
    source = source_branch
    outsider = IntegrationTests::Fixtures.create_user('itest-pr-creator')

    sign_in outsider
    get "#{base}/pull/new"
    assert_response :not_found
    post "#{base}/pull", params: { pull_request: {
      title: 'itest web create denied', source_branch: source, target_branch: repo.default_branch
    } }
    assert_response :not_found
    refute repo.pull_requests.exists?(title: 'itest web create denied')
  end

  # --- edit / state ------------------------------------------------------------------

  def test_edit_title_body_and_labels
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web edit')
    label = new_label

    sign_in alice
    patch pr_path(pull), params: { pull_request: { title: 'itest web edited', body: 'itest new body' } }, as: :json
    assert_response :success
    assert_equal I18n.t('repos.pull_requests.show.update_success'), response.parsed_body['message']
    assert_equal [ 'itest web edited', 'itest new body' ], pull.reload.values_at(:title, :body)

    patch pr_path(pull), params: { pull_request: { label_ids: label.id.to_s } }, as: :json
    assert_response :success
    assert_equal [ label.id ], pull.reload.labels.map(&:id)

    patch pr_path(pull), params: { pull_request: { label_ids: '' } }, as: :json
    assert_response :success
    assert_empty pull.reload.labels
  end

  # current_user.can_change_pr_target_branch? gates this: the author (or
  # anyone who can update the PR) may retarget it to another existing branch.
  def test_change_target_branch
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web retarget')
    other_target = "itest-pr-retarget-#{SecureRandom.hex(3)}"
    IntegrationTests::Fixtures.branch(repo, name: other_target)

    sign_in alice
    patch pr_path(pull), params: { pull_request: { target_branch: other_target } }, as: :json
    assert_response :success
    assert_equal other_target, pull.reload.target_branch
  end

  def test_close_reopen_and_draft_toggle
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web states')

    sign_in alice
    post "#{pr_path(pull)}/toggle_draft"
    assert_redirected_to pr_path(pull)
    assert pull.reload.draft?

    post "#{pr_path(pull)}/toggle_draft"
    refute pull.reload.draft?

    post "#{pr_path(pull)}/close"
    assert_redirected_to pr_path(pull)
    assert_equal I18n.t('repos.pull_requests.show.close_success'), flash[:notice]
    assert pull.reload.closed?

    post "#{pr_path(pull)}/close"
    assert_equal I18n.t('repos.pull_requests.errors.merge_already_done'), flash[:alert]

    post "#{pr_path(pull)}/reopen"
    assert_redirected_to pr_path(pull)
    assert_equal I18n.t('repos.pull_requests.show.reopen_success'), flash[:notice]
    assert pull.reload.opened?
  end

  def test_reader_cannot_change_a_pull_request
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web reader')

    sign_in bob
    get pr_path(pull)
    assert_response :success

    patch pr_path(pull), params: { pull_request: { title: 'itest hijacked' } }, as: :json
    assert_response :forbidden
    post "#{pr_path(pull)}/close"
    assert_response :forbidden
    post "#{pr_path(pull)}/toggle_draft"
    assert_response :forbidden

    pull.reload
    assert_equal 'itest web reader', pull.title
    assert pull.opened?
    refute pull.draft?

    pull.close!
    post "#{pr_path(pull)}/reopen"
    assert_response :forbidden
    assert pull.reload.closed?
  end
end
