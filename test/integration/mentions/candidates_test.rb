# frozen_string_literal: true

require_relative '../../test_helper'

# The @mention autocomplete endpoints (mention_candidates of team tickets,
# repo issues and pull requests): who may ask, and who is offered — the
# people around the target, never other accounts of the instance.
class MentionCandidatesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:outsider) { IntegrationTests::Fixtures.create_user('itest-mention-out') }
  shared_fixture(:ticket)   { IntegrationTests::Fixtures.ticket(title: 'itest mention ticket') }
  shared_fixture(:repo)     { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-mention') }
  shared_fixture(:pull)     { IntegrationTests::Fixtures.pull_request(repo) }
  shared_fixture(:personal_repo) do
    IntegrationTests::Fixtures.create_repo(alice, path: 'itest-mention-issues', user: alice).tap do |personal|
      personal.repo_members.create!(user: bob, access_level: :developer, invited_by: alice)
    end
  end

  def usernames(path, q: nil)
    get path, params: { q: }.compact, headers: { 'Accept' => 'application/json' }
    assert_response :success
    JSON.parse(response.body)['items'].map { |item| item['username'] }
  end

  def pull_path = repo_pull_request_mention_candidates_path(team_path, repo.path, pull.iid)

  # A personal-repository issue: its ident is computed (type key + number,
  # counted per repository), so the API's ident is resolved through
  # Ticket.where_ident on the repository's issues
  def issue
    @issue ||= begin
      resp = api_post("#{repo_url(personal_repo.path_with_namespace)}/issues", { title: "itest-mention-#{SecureRandom.hex(4)}" })
      assert_status 201, resp
      personal_repo.issues.where_ident(resp.json['ident']).sole
    end
  end

  def test_ticket_candidates_are_the_team_members
    sign_in alice
    names = usernames(team_ticket_mention_candidates_path(team_path, ticket.id))

    assert_includes names, bob.username
    assert_includes names, carol.username
    refute_includes names, outsider.username
    refute_includes names, alice.username, 'the requester is offered to mention themselves'
    assert_operator names.size, :<=, PageSizes::PAGE_SIZE_MD
  end

  def test_query_matches_by_username_prefix_first_and_never_outsiders
    sign_in alice
    names = usernames(team_ticket_mention_candidates_path(team_path, ticket.id), q: 'demo-b')
    assert_equal bob.username, names.first

    assert_empty usernames(team_ticket_mention_candidates_path(team_path, ticket.id), q: outsider.username)
    assert_empty usernames(team_ticket_mention_candidates_path(team_path, ticket.id), q: '%')
  end

  def test_items_carry_what_the_editor_inserts_and_shows
    sign_in alice
    get team_ticket_mention_candidates_path(team_path, ticket.id), params: { q: bob.username }
    item = JSON.parse(response.body)['items'].first

    assert_equal %w[avatar_color avatar_url id name username], item.keys.sort
    assert_match(/\A#\h{6}\z/, item['avatar_color'])
    assert_equal bob.username, item['username']
  end

  def test_email_search_joins_from_three_chars_and_never_echoes
    sign_in alice
    path = team_ticket_mention_candidates_path(team_path, ticket.id)

    # '@example.com' matches the primary email of every pool member (the demo
    # addresses share the domain) and no username or name
    assert_includes usernames(path, q: '@example.com'), bob.username
    get path, params: { q: '@example.com' }, headers: { 'Accept' => 'application/json' }
    refute response.body.include?(bob.email), 'the matched email must not leak into the response'

    # 'om' sits inside every address but is under the email gate, and no
    # username or name of the pool contains it
    assert_empty usernames(path, q: 'om')
  end

  def test_a_query_matching_several_fields_returns_the_user_once
    sign_in alice
    # bob's username is also the local part of the primary email, so the
    # query hits two fields of the same user in one OR combination
    names = usernames(team_ticket_mention_candidates_path(team_path, ticket.id), q: bob.username)

    assert_includes names, bob.username
    assert_equal 1, names.count(bob.username)
  end

  def test_repo_issue_and_pull_request_candidates
    sign_in alice
    issue_names = usernames(repo_issue_mention_candidates_path(personal_repo.namespace.complete_path, personal_repo.path, issue.id))
    pull_names  = usernames(pull_path)

    [ issue_names, pull_names ].each do |names|
      assert_includes names, bob.username
      refute_includes names, outsider.username
    end
  end

  def test_users_who_may_not_comment_get_no_candidates
    sign_in outsider
    [ team_ticket_mention_candidates_path(team_path, ticket.id), pull_path ].each do |path|
      get path
      assert_includes [ 403, 404 ], response.status, "#{path} answered #{response.status}"
      refute_includes response.body, bob.username
    end
  end

  def test_comment_editors_point_at_their_target
    sign_in alice
    get team_ticket_comments_path(team_path, ticket.id)
    assert_response :success
    assert_select '[data-markdown-editor-mention-url-value=?]', team_ticket_mention_candidates_path(team_path, ticket.id)

    get repo_pull_request_path(team_path, repo.path, pull.iid)
    assert_response :success
    assert_select '[data-markdown-editor-mention-url-value=?]', pull_path
    assert_select '[data-pr-review-mention-url-value=?]', pull_path
  end

  def test_the_toolbar_mention_button_follows_the_mention_url
    sign_in alice
    get team_ticket_comments_path(team_path, ticket.id)
    assert_response :success
    assert_select 'button[data-action=?]', 'click->markdown-editor#mention'

    # The ticket description editor has no mention candidates, so no button
    get "/#{team_path}/tickets/new"
    assert_response :success
    assert_select 'button[data-action=?]', 'click->markdown-editor#mention', count: 0
  end

  def test_a_posted_ticket_comment_links_the_mentioned_user
    sign_in alice
    post team_ticket_comments_path(team_path, ticket.id), params: { body: "ping @#{bob.username}" },
                                                          headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
    assert_response :success

    get team_ticket_comments_path(team_path, ticket.id)
    # The comment row is a turbo frame: the link must leave it to open the profile
    assert_select 'a.gfm-user[href=?][data-turbo-frame="_top"]', user_profile_path(bob.username),
                  text: /#{Regexp.escape(bob.username)}|#{Regexp.escape(bob.name)}/
  end

  def test_knowledge_base_docs_have_no_mention_candidates
    sign_in alice
    doc = IntegrationTests::Fixtures.kb_doc(name: "itest-mention-doc-#{SecureRandom.hex(3)}")
    get team_kb_doc_mention_candidates_path(team_path, doc.id)

    assert_response :not_found
  end
end
