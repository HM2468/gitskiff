# frozen_string_literal: true

require_relative '../../test_helper'

# Repo issue Web pages (RepoIssuesController) for a team repo and a personal
# repo: list, new / create, show, update, assignee and collaborators, delete.
# In the team alice is a developer, bob a member; outsider is in no team.
class RepoIssuesWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-issues-web', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'issues-web', user: administrator)
  end
  shared_fixture(:outsider) { IntegrationTests::Fixtures.create_user('itest-issues-outsider') }

  def base(target = repo) = "/#{target.path_with_namespace}/issues"

  # Creates an issue through the Web form as the signed-in user
  def create_issue(target = repo, **attrs)
    post base(target), params: { ticket: { title: "itest-#{SecureRandom.hex(4)}" }.merge(attrs) }, as: :json
    assert_response :success
    target.issues.find(response.parsed_body.dig('ticket', 'id'))
  end

  def test_team_repo_issue_lifecycle
    sign_in alice
    get "#{base}/new"
    assert_response :success

    issue = create_issue(description: 'itest web issue body')
    assert_equal [ alice.id, repo.id, 'issue' ], [ issue.author_id, issue.repo_id, issue.ticket_type.type_name ]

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

    put "#{base}/#{issue.id}/assignee", params: { ticket: { assignee_id: bob.id } }, as: :json
    assert_response :success
    assert_equal bob.id, response.parsed_body.dig('ticket', 'assignee_id')
    assert_equal bob.id, issue.reload.assignee_id

    put "#{base}/#{issue.id}/collaborators", params: { ticket: { collaborator_ids: [ bob.id ] } }, as: :json
    assert_response :unprocessable_entity, 'the assignee cannot also be a collaborator'

    put "#{base}/#{issue.id}/collaborators", params: { ticket: { collaborator_ids: [ administrator.id ] } }, as: :json
    assert_response :success
    assert_equal [ administrator.id ], response.parsed_body.dig('ticket', 'collaborator_ids')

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
    put "#{base}/#{other.id}/assignee", params: { ticket: { assignee_id: bob.id } }, as: :json
    assert_response :success

    get base, params: { state_id: plain.state_id }
    assert_includes response.body, plain.title
    refute_includes response.body, other.title

    get base, params: { priority: "#{ticket_type.ticket_priority_set_id}:#{other_priority.level}" }
    assert_includes response.body, other.title
    refute_includes response.body, plain.title

    get base, params: { assignee_id: bob.id }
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

  def test_attachments_tab_uploads_and_deletes_a_file
    sign_in alice
    issue = create_issue

    get "#{base}/#{issue.id}/attachments"
    assert_response :success

    post "#{base}/#{issue.id}/attachments", params: {
      files: [ upload_file('itest attachment body', filename: 'itest-issue-attach.txt', content_type: 'text/plain') ]
    }
    assert_response :success
    attach = issue.attach_files.find_by!(name: 'itest-issue-attach.txt')
    assert_equal alice.id, attach.user_id

    get "#{base}/#{issue.id}/attachments"
    assert_includes response.body, 'itest-issue-attach.txt'

    get "#{base}/#{issue.id}/activities"
    assert_includes response.body,
                     I18n.t('discussions.activities.actions.ticket_upload_attach_html', after: attach.name)

    delete "#{base}/#{issue.id}/attachments/#{attach.id}"
    assert_response :success
    refute AttachFile.exists?(attach.id)
  end

  def test_create_rejects_a_blank_title
    sign_in alice
    post base, params: { ticket: { title: '' } }, as: :json
    assert_response :unprocessable_entity
    assert response.parsed_body['error'].present?
  end

  def test_issues_of_another_repo_are_not_found
    other = IntegrationTests::Fixtures.create_repo(team, path: 'issues-web-other', user: administrator)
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

  # Repo issues follow the repo access level (RepoConcerns::Issue): editing
  # needs write access, deleting repo admin access or authorship. bob is a
  # member, i.e. Reader on team repos: he reads the issue but changes nothing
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

  # Personal repos use the hidden global repo_issue type and have no team
  def test_personal_repo_issues
    owner = IntegrationTests::Fixtures.create_user('itest-issues-owner')
    personal = IntegrationTests::Fixtures.create_repo(owner, path: 'issues-web-personal', user: owner)

    sign_in owner
    get "#{base(personal)}/new"
    assert_response :success
    issue = create_issue(personal, description: 'itest personal body')
    assert_equal [ 0, 'repo_issue' ], [ issue.team_id.to_i, issue.ticket_type.type_name ]

    get base(personal)
    assert_response :success
    assert_includes response.body, issue.title

    get "#{base(personal)}/#{issue.id}"
    assert_response :success

    put "#{base(personal)}/#{issue.id}", params: { ticket: { title: "#{issue.title}-edited" } }, as: :json
    assert_response :success
    assert issue.reload.title.end_with?('-edited')

    put "#{base(personal)}/#{issue.id}/assignee", params: { ticket: { assignee_id: owner.id } }, as: :json
    assert_response :success
    assert_equal owner.id, issue.reload.assignee_id

    sign_in outsider
    get "#{base(personal)}/#{issue.id}"
    assert_response :not_found

    sign_in owner
    delete "#{base(personal)}/#{issue.id}"
    assert_redirected_to base(personal)
    refute Ticket.unscoped.exists?(issue.id)
  end
end
