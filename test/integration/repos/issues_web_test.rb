# frozen_string_literal: true

require_relative '../../test_helper'

# The repository ticket tab (Repos::IssuesController). A personal repository owns
# its issues: list, new / create, show, update, assignee and collaborators,
# delete, discussions. alice owns the repo, bob reads it, carol writes to it;
# outsider has no access. A team repository's tab (/tickets) only lists the
# team tickets bound to it; their pages and actions are the team's.
class RepoIssuesWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(alice, path: 'issues-web', user: alice).tap do |personal|
      personal.repo_members.create!(user: bob, access_level: :reader, invited_by: alice)
      personal.repo_members.create!(user: carol, access_level: :developer, invited_by: alice)
    end
  end
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-issues-web', members: { alice => TeamRole::DEVELOPER })
  end
  shared_fixture(:team_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'issues-web-team', user: administrator)
  end
  shared_fixture(:outsider) { IntegrationTests::Fixtures.create_user('itest-issues-outsider') }

  def base(target = repo) = "/#{target.path_with_namespace}/issues"

  # Creates an issue through the Web form as the signed-in user
  def create_issue(target = repo, **attrs)
    post base(target), params: { ticket: { title: "itest-#{SecureRandom.hex(4)}" }.merge(attrs) }, as: :json
    assert_response :success
    target.issues.find(response.parsed_body.dig('ticket', 'id'))
  end

  def test_personal_repo_issue_lifecycle
    sign_in alice
    get "#{base}/new"
    assert_response :success

    issue = create_issue(description: 'itest web issue body')
    assert_equal [ alice.id, repo.id, 0, 'repo_issue' ],
                 [ issue.author_id, issue.repo_id, issue.team_id.to_i, issue.ticket_type.type_name ]
    get base
    assert_response :success
    assert_includes response.body, issue.title

    get base, params: { q: 'zzz-itest-no-match' }
    assert_response :success
    refute_includes response.body, issue.title

    get "#{base}/#{issue.id}"
    assert_response :success
    assert_includes response.body, 'itest web issue body'

    title = "#{issue.title}-edited"
    put "#{base}/#{issue.id}", params: { ticket: { title:, description: 'edited' } }, as: :json
    assert_response :success
    assert_equal [ title, 'edited' ], [ issue.reload.title, issue.description ]

    delete "#{base}/#{issue.id}"
    assert_redirected_to base
    assert flash[:notice].present?, 'the author deletes their own issue'
    refute Ticket.unscoped.exists?(issue.id), 'repo issues are deleted permanently'

    get "#{base}/#{issue.id}"
    assert_response :not_found
  end

  def test_assignee_and_collaborators
    sign_in alice
    issue = create_issue

    put "#{base}/#{issue.id}/assignee", params: { ticket: { assignee_id: carol.id } }, as: :json
    assert_response :success
    assert_equal carol.id, response.parsed_body.dig('ticket', 'assignee_id')
    assert_equal carol.id, issue.reload.assignee_id

    put "#{base}/#{issue.id}/collaborators", params: { ticket: { collaborator_ids: [ carol.id ] } }, as: :json
    assert_response :unprocessable_entity, 'the assignee cannot also be a collaborator'

    put "#{base}/#{issue.id}/collaborators", params: { ticket: { collaborator_ids: [ bob.id ] } }, as: :json
    assert_response :success
    assert_equal [ bob.id ], response.parsed_body.dig('ticket', 'collaborator_ids')

    put "#{base}/#{issue.id}/collaborators", params: { ticket: { collaborator_ids: [] } }, as: :json
    assert_response :success
    assert_empty issue.reload.ticket_collaborators

    put "#{base}/#{issue.id}/assignee", params: { ticket: { assignee_id: '' } }, as: :json
    assert_response :success
    assert_equal 0, issue.reload.assignee_id.to_i, 'a blank assignee clears it'
  end

  # LIST_FILTERS beyond q: assignee_id ('unassigned' or a user id),
  # priority ("set_id:level") and state_id — see Tickets::DashboardListService.
  def test_list_filters_by_assignee_priority_and_state
    sign_in alice
    tag = SecureRandom.hex(3)
    plain = create_issue(title: "itest-filter-#{tag}-plain")
    other = create_issue(title: "itest-filter-#{tag}-other")

    ticket_type = plain.ticket_type
    other_state = ticket_type.ticket_states.where.not(id: plain.state_id).order(:serial).first
    other_priority = ticket_type.ticket_priorities.where.not(level: plain.priority_id).order(:level).first

    put "#{base}/#{other.id}", params: { ticket: { state_id: other_state.id, priority_id: other_priority.level } }, as: :json
    assert_response :success
    put "#{base}/#{other.id}/assignee", params: { ticket: { assignee_id: carol.id } }, as: :json
    assert_response :success

    get base, params: { state_id: plain.state_id }
    assert_includes response.body, plain.title
    refute_includes response.body, other.title

    get base, params: { priority: "#{ticket_type.ticket_priority_set_id}:#{other_priority.level}" }
    assert_includes response.body, other.title
    refute_includes response.body, plain.title

    get base, params: { assignee_id: carol.id }
    assert_includes response.body, other.title
    refute_includes response.body, plain.title

    get base, params: { assignee_id: 'unassigned' }
    assert_includes response.body, plain.title
    refute_includes response.body, other.title
  end

  # --- discussions: activities + attachments tabs --------------------------

  def test_activities_tab_lists_the_creation_entry
    sign_in alice
    issue = create_issue

    get "#{base}/#{issue.id}/activities"
    assert_response :success
    assert_includes response.body, I18n.t('discussions.activities.actions.ticket_create_html')
  end

  # Attachments live in a team's storage: a personal repository's issues have
  # an attachments tab without an upload form, and uploads are refused
  def test_attachments_tab_offers_no_upload_on_a_personal_repo
    sign_in alice
    issue = create_issue

    get "#{base}/#{issue.id}/attachments"
    assert_response :success
    assert_select 'input[type=file]', 0

    post "#{base}/#{issue.id}/attachments", params: {
      files: [ upload_file('itest attachment body', filename: 'itest-issue-attach.txt', content_type: 'text/plain') ]
    }
    assert_not issue.attach_files.exists?(name: 'itest-issue-attach.txt')
  end

  def test_create_rejects_a_blank_title
    sign_in alice
    post base, params: { ticket: { title: '' } }, as: :json
    assert_response :unprocessable_entity
    assert response.parsed_body['error'].present?
  end

  def test_issues_of_another_repo_are_not_found
    other = IntegrationTests::Fixtures.create_repo(alice, path: 'issues-web-other', user: alice)
    sign_in alice
    issue = create_issue(other)

    get "#{base}/#{issue.id}"
    assert_response :not_found
    put "#{base}/#{issue.id}", params: { ticket: { title: 'itest-moved' } }, as: :json
    assert_response :not_found
    delete "#{base}/#{issue.id}"
    assert_response :not_found
    assert Ticket.exists?(issue.id)
  end

  # Personal-repository issues follow the repo access level (RepoConcerns::Issue):
  # editing needs write access, deleting repo admin access or authorship. bob
  # is a reader: he reads the issue but changes nothing
  def test_readers_cannot_edit_or_delete_someone_elses_issue
    sign_in alice
    issue = create_issue

    sign_in bob
    get "#{base}/#{issue.id}"
    assert_response :success

    title = issue.title
    put "#{base}/#{issue.id}", params: { ticket: { title: "#{title}-by-bob" } }, as: :json
    assert_response :forbidden
    assert_equal title, issue.reload.title

    delete "#{base}/#{issue.id}"
    assert_redirected_to base
    assert flash[:alert].present?
    assert Ticket.exists?(issue.id)
  end

  def test_outsiders_are_rejected
    sign_in alice
    issue = create_issue

    count = repo.issues.count
    sign_in outsider
    get base
    assert_response :not_found
    get "#{base}/#{issue.id}"
    assert_response :not_found
    post base, params: { ticket: { title: 'itest-outsider' } }, as: :json
    assert_response :not_found
    assert_equal count, repo.issues.count
  end

  # --- a team repository's Tickets tab ---------------------------------------

  def test_team_repo_tab_lists_the_bound_team_tickets
    bound = IntegrationTests::Fixtures.ticket(team:, user: alice, title: "itest-bound-#{SecureRandom.hex(3)}")
    bound.update_columns(repo_id: team_repo.id)
    unbound = IntegrationTests::Fixtures.ticket(team:, user: alice, title: "itest-unbound-#{SecureRandom.hex(3)}")
    tickets = "/#{team_repo.path_with_namespace}/tickets"
    team_path = team.complete_path.presence || team.path

    sign_in alice
    get base(team_repo), params: { q: 'x' }
    assert_redirected_to "#{tickets}?q=x", 'the issues path of a team repository is its Tickets tab'

    get tickets
    assert_response :success
    assert_includes response.body, bound.title
    refute_includes response.body, unbound.title
    assert_includes response.body, "/#{team_path}/tickets/#{bound.id}", 'rows open the team ticket page'

    get "#{base(team_repo)}/new"
    assert_redirected_to "/#{team_path}/tickets/new?repo_id=#{team_repo.id}"
    get "#{base(team_repo)}/#{bound.id}"
    assert_redirected_to "/#{team_path}/tickets/#{bound.id}"

    post base(team_repo), params: { ticket: { title: 'itest-team-repo' } }, as: :json
    assert_response :not_found
    put "#{base(team_repo)}/#{bound.id}", params: { ticket: { title: 'itest-renamed' } }, as: :json
    assert_response :not_found
    delete "#{base(team_repo)}/#{bound.id}"
    assert_response :not_found
    get "#{base(team_repo)}/#{bound.id}/activities"
    assert_response :not_found
    assert_equal [ bound.title, team_repo.id ], [ bound.reload.title, bound.repo_id ]
  end

  def test_personal_repo_tickets_path_is_its_issues
    sign_in alice
    get "/#{repo.path_with_namespace}/tickets"
    assert_redirected_to base
  end
end
