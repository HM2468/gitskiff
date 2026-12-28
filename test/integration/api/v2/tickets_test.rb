# frozen_string_literal: true

require_relative '../../../test_helper'

# Team tickets and ticket metadata: /teams/{team_namespace}/tickets[/{ident}[/children|/comments[/{id}]]],
# /teams/{team_namespace}/ticket_types|ticket_states|ticket_priorities|labels.
# Fixtures: a team of the class's own (team_path; alice Developer, bob
# Member), created through the production service — the list cases compare
# totals across requests, which the ticket writers of other lanes would
# shift in the demo team. Tickets are created just-in-time by the token
# owner (alice) and by bob; the type / state / priority / label presets are
# the copies the team gets of seed 002, so the metadata endpoints always
# answer with the seeded sets. Write tests create their own
# `itest-` tickets and delete them again.
class TicketsIntegrationTest < IntegrationTests::TestCase
  LIST     = '/teams/{team_namespace}/tickets'
  SHOW     = '/teams/{team_namespace}/tickets/{ident}'
  CHILDREN = '/teams/{team_namespace}/tickets/{ident}/children'
  COMMENTS = '/teams/{team_namespace}/tickets/{ident}/comments'
  COMMENT  = '/teams/{team_namespace}/tickets/{ident}/comments/{id}'
  META     = %w[ticket_types ticket_states ticket_priorities labels].freeze

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-tickets',
                                           members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER })
  end

  def team_path = team.path
  def base      = "/teams/#{team_path}"

  # A visible, non repo-issue type to create tickets with (seed 002 presets)
  def a_type
    @a_type ||= api_get("#{base}/ticket_types").tap { |r| assert_status 200, r }.json
                              .find { |t| t['type_name'] != 'repo_issue' } ||
                flunk("#{team_path} needs a team ticket type")
  end

  # api_key of the seeded deadline field, present on every team ticket type
  def deadline_api_key
    @deadline_api_key ||= a_type['fields'].find { |f| f['field_key'] == 'cf_deadline' }['api_key']
  end

  def create_ticket_via_api(tok, **attrs)
    resp = api_post("#{base}/tickets", { ticket_type_id: a_type['id'] }.merge(attrs), token: tok)
    assert_status 201, resp
    resp.json
  end

  # Backdrop of the read cases: two tickets by the token owner (one assigned to
  # her), one carrying a dynamic field value, and one by bob (Member) whose
  # writes the owner must not touch.
  def ticket_board
    @ticket_board ||= begin
      owned      = create_ticket_via_api(token, title: 'itest owned ticket')
      assigned   = create_ticket_via_api(token, title: 'itest assigned to owner', assignee_id: alice.id)
      with_field = create_ticket_via_api(token, title: 'itest ticket with field values',
                                                       field_values: { deadline_api_key => 30.days.from_now.to_date.to_s })
      by_bob     = create_ticket_via_api(token_for(bob), title: 'itest ticket by another member')
      { owned:, assigned:, with_field:, by_bob: }
    end
  end

  # Tickets created by the token owner in the team
  def created
    @created ||= begin
      ticket_board
      api_get("#{base}/tickets", sub: 'created', per_page: 100).tap { |r| assert_status 200, r }.json
    end
  end

  def a_ticket = created.first || flunk("#{user_path} needs a ticket in #{team_path}")

  # A parent ticket with one sub-ticket, both by the token owner
  def subtree
    @subtree ||= begin
      parent = create_ticket_via_api(token, title: 'itest parent ticket')
      child  = create_ticket_via_api(token, title: 'itest sub-ticket', parent_ident: parent['ident'])
      { parent:, child: }
    end
  end

  # Creates a ticket, yields it and always deletes it again
  def with_ticket(**attrs)
    resp = api_post("#{base}/tickets", { title: "itest-#{Time.current.to_i}-#{rand(1000)}", ticket_type_id: a_type['id'] }.merge(attrs))
    assert_status 201, resp
    ticket = resp.json
    yield ticket, resp
  ensure
    api_delete("#{base}/tickets/#{ticket['ident']}") if ticket
  end

  # --- GET tickets -------------------------------------------------------

  def test_list_defaults_to_top_level_tickets
    ticket_board
    resp = api_get("#{base}/tickets", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, LIST

    refute_empty resp.json
    assert(resp.json.all? { |t| t['parent_id'].zero? }, 'sub=all without filters lists top-level tickets')
    assert_equal resp.header('x-total-count'), api_get("#{base}/tickets", sub: 'all').header('x-total-count')
  end

  def test_sub_lists
    ticket_board
    assigned = api_get("#{base}/tickets", sub: 'assigned', per_page: 100)
    mine     = api_get("#{base}/tickets", sub: 'my_tickets', per_page: 100)
    [ assigned, mine ].each do |resp|
      assert_status 200, resp
      assert_matches_spec resp, :get, LIST
    end

    refute_empty created
    assert(created.all? { |t| t.dig('author', 'username') == user_path })
    assert(assigned.json.all? { |t| t.dig('assignee', 'username') == user_path })
    assert_empty (created + assigned.json).map { |t| t['id'] } - mine.json.map { |t| t['id'] },
                 'my_tickets covers created and assigned'
  end

  def test_filters_by_type_state_and_title
    { ticket_type_id: 'ticket_type_id', state_id: 'state_id' }.each do |param, key|
      resp = api_get("#{base}/tickets", sub: 'created', param => a_ticket[key], per_page: 100)
      assert_status 200, resp
      assert_includes resp.json.map { |t| t['id'] }, a_ticket['id']
      assert(resp.json.all? { |t| t[key] == a_ticket[key] }, "#{param} filter")
    end

    found = api_get("#{base}/tickets", q: a_ticket['title'].upcase, per_page: 100).json
    assert_includes found.map { |t| t['id'] }, a_ticket['id'], 'q is case-insensitive'
    assert_empty api_get("#{base}/tickets", q: 'zzz-itest-no-match').json
  end

  def test_q_fulltext_matches_descriptions
    ticket_board
    with_ticket(title: 'itest plain heading', description: 'spectral-calibration runbook') do |ticket, _resp|
      found = api_get("#{base}/tickets", q: 'spectral', per_page: 100)
      assert_status 200, found
      assert_includes found.json.map { |t| t['id'] }, ticket['id'], 'q searches descriptions'
      assert_empty api_get("#{base}/tickets", q: 'spectral-absentterm').json
    end
  end

  def test_filter_by_assignee
    assignee = ticket_board[:assigned]['assignee'] or flunk('the board ticket must be assigned')

    resp = api_get("#{base}/tickets", assignee_id: assignee['id'], per_page: 100)
    assert_status 200, resp
    refute_empty resp.json
    assert(resp.json.all? { |t| t.dig('assignee', 'id') == assignee['id'] })

    unassigned = api_get("#{base}/tickets", assignee_id: 'unassigned', per_page: 100)
    assert_status 200, unassigned
    assert(unassigned.json.all? { |t| t['assignee'].nil? })
  end

  def test_list_paginates
    ticket_board
    total = created.size
    assert_operator total, :>=, 2, 'the board creates at least two tickets as the owner'

    second = api_get("#{base}/tickets", sub: 'created', per_page: 1, page: 2)
    assert_status 200, second
    assert_equal created[1]['id'], second.json.first['id']
    assert_equal total.to_s, second.header('x-total-pages')
    assert_includes second.header('link').to_s, 'rel="prev"'
  end

  def test_list_rejects_invalid_sub
    %w[recycle_bin bogus].each do |sub|
      resp = api_get("#{base}/tickets", sub:)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'sub')
      assert_matches_spec resp, :get, LIST
    end
  end

  # --- GET tickets/{ident} -----------------------------------------------

  def test_show_matches_list_row
    resp = api_get("#{base}/tickets/#{a_ticket['ident']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW

    keys = %w[id ident title state_id ticket_type_id priority_level author assignee]
    assert_equal a_ticket.slice(*keys), resp.json.slice(*keys)
  end

  # Custom fields have no field_key; they must not collapse into one entry
  def test_field_values_are_keyed_by_api_key
    resp = api_get("#{base}/tickets/#{ticket_board[:with_field]['ident']}")
    assert_status 200, resp

    refute_empty resp.json['field_values'], 'the board ticket carries a field value'
    resp.json['field_values'].each do |key, value|
      assert_equal key, value['api_key']
      refute_empty key
    end
  end

  def test_show_unknown_ident
    resp = api_get("#{base}/tickets/NO-SUCH-ITEST")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, SHOW
    assert_error api_get("#{base}/tickets/NO-SUCH-ITEST/children"), 404, 'not_found'
  end

  # --- GET tickets/{ident}/children --------------------------------------

  def test_children_contain_sub_tickets
    tree = subtree
    resp = api_get("#{base}/tickets/#{tree[:parent]['ident']}/children", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, CHILDREN
    assert_includes resp.json.map { |t| t['id'] }, tree[:child]['id']
    assert(resp.json.all? { |t| t['parent_id'] == tree[:parent]['id'] })
  end

  def test_children_of_leaf_ticket_are_empty
    leaf = subtree[:child]

    resp = api_get("#{base}/tickets/#{leaf['ident']}/children")
    assert_status 200, resp
    assert_empty resp.json
  end

  # --- Metadata ----------------------------------------------------------

  def test_ticket_types_cover_listed_tickets
    resp = api_get("#{base}/ticket_types")
    assert_status 200, resp
    assert_matches_spec resp, :get, '/teams/{team_namespace}/ticket_types'

    refute_empty resp.json
    assert(resp.json.all? { |t| t['visible'] })
    assert(resp.json.all? { |t| t['fields'].any? { |f| f['field_key'] == 'cf_title' } }, 'every type has a title field')

    # The key of a type's ticket idents, unique within the team
    keys = resp.json.map { |t| t['ident_key'] }
    assert(keys.all? { |key| key.match?(Gitskiff::Regex::TICKET_IDENT_KEY_PATTERN) }, 'every type carries its ident key')
    assert_equal keys.uniq, keys, 'ident keys are unique within the team'
    resp.json.each do |type|
      keys = type['fields'].map { |f| f['api_key'] }
      assert_equal keys.uniq, keys, "api_key must be unique within #{type['type_name']}"
      type['fields'].each { |f| assert_equal f['field_key'] || "field_#{f['id']}", f['api_key'] }
    end
    type_ids = resp.json.map { |t| t['id'] }
    assert_empty created.map { |t| t['ticket_type_id'] }.uniq - type_ids
  end

  # Each ticket type binds its own state set; the list covers every type's set.
  # Tickets keep their state when a type switches sets (no remap), so a ticket
  # state is not required to belong to its type's current set.
  def test_ticket_states_cover_each_type_set
    states = api_get("#{base}/ticket_states")
    assert_status 200, states
    assert_matches_spec states, :get, '/teams/{team_namespace}/ticket_states'
    refute_empty states.json
    states.json.group_by { |s| s['ticket_state_set_id'] }.each_value do |set|
      serials = set.map { |s| s['serial'] }
      assert_equal serials.sort, serials, 'workflow order within a set'
    end

    type_sets = api_get("#{base}/ticket_types").json.map { |t| t['ticket_state_set_id'] }.uniq
    assert_empty type_sets - states.json.map { |s| s['ticket_state_set_id'] }, 'every type state set is listed'
  end

  def test_ticket_states_of_one_type
    type = api_get("#{base}/ticket_types").json.first or flunk('team needs a ticket type')
    resp = api_get("#{base}/ticket_states", ticket_type_id: type['id'])
    assert_status 200, resp
    refute_empty resp.json
    assert(resp.json.all? { |s| s['ticket_state_set_id'] == type['ticket_state_set_id'] })

    invalid = api_get("#{base}/ticket_states", ticket_type_id: 999_999_999)
    assert_error invalid, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], invalid.json.dig('error', 'details', 'ticket_type_id')
    assert_matches_spec invalid, :get, '/teams/{team_namespace}/ticket_states'
  end

  def test_ticket_priorities
    priorities = api_get("#{base}/ticket_priorities")
    assert_status 200, priorities
    assert_matches_spec priorities, :get, '/teams/{team_namespace}/ticket_priorities'
    refute_empty priorities.json
    levels = priorities.json.map { |p| p['level'] }
    assert_equal levels.sort, levels
  end

  def test_labels
    resp = api_get("#{base}/labels", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, '/teams/{team_namespace}/labels'
    refute_empty resp.json
    assert_equal resp.json.size, resp.json.map { |l| l['id'] }.uniq.size
  end

  # --- Auth and visibility -----------------------------------------------

  def test_endpoints_require_valid_token
    paths = { "#{base}/tickets" => LIST, "#{base}/tickets/#{a_ticket['ident']}" => SHOW,
              "#{base}/tickets/#{a_ticket['ident']}/children" => CHILDREN,
              "#{base}/tickets/#{a_ticket['ident']}/comments" => COMMENTS }
    META.each { |m| paths["#{base}/#{m}"] = "/teams/{team_namespace}/#{m}" }

    paths.each do |path, template|
      resp = api_get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_comments_list
    resp = api_get("#{base}/tickets/#{a_ticket['ident']}/comments")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, COMMENTS
    assert(resp.json.all? { |c| c['parent_id'].nil? }, 'team ticket threads are flat')

    resp = api_get("#{base}/tickets/NO-SUCH-ITEST/comments")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, COMMENTS
  end

  def test_unknown_and_foreign_teams_answer_not_found
    resp = api_get('/teams/no-such-team-itest/tickets')
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, LIST
    META.each { |m| assert_error api_get("/teams/no-such-team-itest/#{m}"), 404, 'not_found' }

    assert_error api_get("/teams/#{foreign_team.path}/tickets"), 404, 'not_found'
  end

  # --- writes ------------------------------------------------------------

  def test_create_update_and_delete_ticket
    with_ticket(description: 'created by itest') do |ticket, created|
      assert_matches_spec created, :post, LIST
      assert_equal ticket['ident'], created.header('location').to_s.split('/').last
      assert_equal [ a_type['id'], user_path ], [ ticket['ticket_type_id'], ticket.dig('author', 'username') ]

      url = "#{base}/tickets/#{ticket['ident']}"
      patched = api_patch(url, { title: "#{ticket['title']}-edited" })
      assert_status 200, patched
      assert_matches_spec patched, :patch, SHOW
      assert_equal "#{ticket['title']}-edited", patched.json['title']
      assert_equal 'created by itest', patched.json['description'], 'keys not sent stay unchanged'

      deleted = api_delete(url)
      assert_equal 204, deleted.status
      assert_error api_get(url), 404, 'not_found'
      refute_includes api_get("#{base}/tickets", q: ticket['title']).json.map { |t| t['id'] }, ticket['id']
    end
  end

  def test_delete_removes_sub_tickets
    with_ticket do |parent|
      child = api_post("#{base}/tickets", { title: "itest-child-#{rand(1000)}", ticket_type_id: a_type['id'],
                                            parent_ident: parent['ident'] })
      assert_status 201, child
      assert_equal parent['id'], child.json['parent_id']

      assert_equal 204, api_delete("#{base}/tickets/#{parent['ident']}").status
      assert_error api_get("#{base}/tickets/#{child.json['ident']}"), 404, 'not_found'
    end
  end

  def test_create_ticket_validation
    [
      [ { ticket_type_id: a_type['id'] }, 'title' ],
      [ { title: 'itest-bad' }, 'ticket_type_id' ],
      [ { title: 'itest-bad', ticket_type_id: 999_999_999 }, 'ticket_type_id' ],
      [ { title: 'itest-bad', ticket_type_id: a_type['id'], priority_level: 999_999 }, 'priority_level' ],
      [ { title: 'itest-bad', ticket_type_id: a_type['id'], parent_ident: 'NO-SUCH-ITEST' }, 'parent_ident' ],
      [ { title: 'itest-bad', ticket_type_id: a_type['id'], field_values: { no_such_field: 1 } }, 'field_values.no_such_field' ]
    ].each do |body, key|
      resp = api_post("#{base}/tickets", body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
      assert_matches_spec resp, :post, LIST
    end

    repo_issue = api_get("#{base}/ticket_types").json.find { |t| t['type_name'] == 'repo_issue' }
    assert_error api_post("#{base}/tickets", { title: 'itest-bad', ticket_type_id: repo_issue['id'] }), 422, 'validation_failed' if repo_issue
  end

  def test_update_ticket_validation
    with_ticket do |ticket|
      url = "#{base}/tickets/#{ticket['ident']}"
      assert_error api_patch(url, { title: '' }), 422, 'validation_failed'
      assert_error api_patch(url, { priority_level: 999_999 }), 422, 'validation_failed'
      assert_error api_patch("#{base}/tickets/NO-SUCH-ITEST", { title: 'x' }), 404, 'not_found'
    end
  end

  # Writes are author-only. The empty body changes nothing even if the check
  # regressed; DELETE is not probed on real data.
  def test_update_foreign_ticket_is_forbidden
    foreign = ticket_board[:by_bob]

    resp = api_patch("#{base}/tickets/#{foreign['ident']}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, SHOW
  end

  def test_comment_lifecycle
    with_ticket do |ticket|
      url = "#{base}/tickets/#{ticket['ident']}/comments"

      first = api_post(url, { body: 'itest comment' })
      assert_status 201, first
      assert_matches_spec first, :post, COMMENTS
      assert_equal [ 'itest comment', user_path ], [ first.json['body'], first.json.dig('author', 'username') ]
      assert_includes first.header('location').to_s, "/comments/#{first.json['id']}"
      second = api_post(url, { body: 'itest second' })
      assert_status 201, second

      list = api_get(url)
      assert_status 200, list
      assert_equal [ first.json['id'], second.json['id'] ], list.json.map { |c| c['id'] }, 'oldest first'

      edited = api_patch("#{url}/#{first.json['id']}", { body: 'itest comment edited' })
      assert_status 200, edited
      assert_matches_spec edited, :patch, COMMENT
      assert_equal 'itest comment edited', edited.json['body']

      removed = api_delete("#{url}/#{first.json['id']}")
      assert_equal 204, removed.status
      assert_equal [ second.json['id'] ], api_get(url).json.map { |c| c['id'] }
    end
  end

  def test_comment_validation
    with_ticket do |ticket|
      url = "#{base}/tickets/#{ticket['ident']}/comments"
      resp = api_post(url, { body: ' ' })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, COMMENTS

      comment = api_post(url, { body: 'itest comment' }).json
      resp = api_patch("#{url}/#{comment['id']}", { body: '' })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :patch, COMMENT

      resp = api_patch("#{url}/999999999", { body: 'x' })
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :patch, COMMENT
      resp = api_delete("#{url}/999999999")
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :delete, COMMENT
    end
  end

  # Only the author edits a comment. The edit carries the original body, so
  # nothing changes even if the check regressed.
  def test_edit_foreign_comment_is_forbidden
    ticket = ticket_board[:owned]
    comment = api_post("#{base}/tickets/#{ticket['ident']}/comments", { body: 'itest comment by another member' },
                       token: token_for(bob))
    assert_status 201, comment

    resp = api_patch("#{base}/tickets/#{ticket['ident']}/comments/#{comment.json['id']}", { body: comment.json['body'] })
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, COMMENT
  end

  # --- sprint-managed due date ---------------------------------------------

  # Creates a sprint through the API under test and always deletes it again
  def with_sprint(**attrs)
    resp = api_post("#{base}/sprints", { title: "itest-#{SecureRandom.hex(4)}" }.merge(attrs))
    assert_status 201, resp
    sprint = resp.json
    yield sprint
  ensure
    api_delete("#{base}/sprints/#{sprint['id']}") if sprint
  end

  def db_deadline_of(api_ticket)
    team.tickets.find(api_ticket['id']).field_value_for(Ticket::DEADLINE_FIELD_KEY)&.value_dt
  end

  def test_sprint_assignment_manages_the_due_date
    with_sprint(start_date: '2032-01-05', end_date: '2032-01-18') do |sprint|
      with_ticket(sprint_id: sprint['id']) do |ticket, created|
        assert_matches_spec created, :post, LIST
        # created directly in the sprint: the due date is synced to its end
        assert_equal Date.new(2032, 1, 18), db_deadline_of(ticket).to_date

        # user submissions for the managed due date are rejected and roll
        # back the whole save
        url = "#{base}/tickets/#{ticket['ident']}"
        denied = api_patch(url, { title: 'must not stick', field_values: { deadline_api_key => '2030-01-15' } })
        assert_error denied, 422, 'validation_failed'
        assert_matches_spec denied, :patch, SHOW
        shown = api_get(url).tap { |r| assert_status 200, r }
        assert_equal ticket['title'], shown.json['title'], 'the whole save rolled back'

        # leaving the sprint keeps the synced due date and re-enables edits
        assert_status 200, api_patch(url, { sprint_id: nil })
        assert_equal Date.new(2032, 1, 18), db_deadline_of(ticket).to_date
        edited = api_patch(url, { field_values: { deadline_api_key => '2033-05-05' } })
        assert_status 200, edited
        assert_equal Date.new(2033, 5, 5), db_deadline_of(ticket).to_date
      end
    end
  end

  def test_create_inside_a_sprint_rejects_a_due_date_submission
    with_sprint(start_date: '2032-01-05', end_date: '2032-01-18') do |sprint|
      before = team.tickets.count
      resp = api_post("#{base}/tickets", { title: 'itest sprint deadline', ticket_type_id: a_type['id'],
                                           sprint_id: sprint['id'],
                                           field_values: { deadline_api_key => '2030-01-15' } })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, LIST
      assert_equal before, team.tickets.count, 'no ticket row survives the rejected save'
    end
  end
end
