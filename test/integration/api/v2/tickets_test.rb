# frozen_string_literal: true

require_relative 'e2e_helper'

# Team tickets and ticket metadata: /teams/{team_namespace}/tickets[/{ident}[/children|/comments[/{id}]]],
# /teams/{team_namespace}/ticket_types|ticket_states|ticket_priorities|labels.
# Fixture: team_path (API_E2E_TEAM) has tickets created by user_path. Ids, idents and titles are derived from responses.
# Optional: API_E2E_FOREIGN_TEAM. Write tests create their own `e2e-` tickets and delete them again.
class TicketsE2ETest < ApiE2E::TestCase
  LIST     = '/teams/{team_namespace}/tickets'
  SHOW     = '/teams/{team_namespace}/tickets/{ident}'
  CHILDREN = '/teams/{team_namespace}/tickets/{ident}/children'
  COMMENTS = '/teams/{team_namespace}/tickets/{ident}/comments'
  COMMENT  = '/teams/{team_namespace}/tickets/{ident}/comments/{id}'
  META     = %w[ticket_types ticket_states ticket_priorities labels].freeze

  def base = "/teams/#{team_path}"

  def created
    self.class.cache[:created_tickets] ||=
      get("#{base}/tickets", sub: 'created', per_page: 100).tap { |r| assert_status 200, r }.json
  end

  def a_ticket = created.first || flunk("#{user_path} needs a ticket in #{team_path}")

  # A visible, non repo-issue type to create tickets with
  def a_type
    self.class.cache[:a_type] ||= get("#{base}/ticket_types").json.find { |t| t['type_name'] != 'repo_issue' } ||
                                  flunk("#{team_path} needs a team ticket type")
  end

  # Creates an e2e ticket, yields it and always deletes it again
  def with_ticket(**attrs)
    resp = post("#{base}/tickets", { title: "e2e-#{Time.now.to_i}-#{rand(1000)}", ticket_type_id: a_type['id'] }.merge(attrs))
    assert_status 201, resp
    ticket = resp.json
    yield ticket, resp
  ensure
    delete("#{base}/tickets/#{ticket['ident']}") if ticket
  end

  # --- GET tickets -------------------------------------------------------

  def test_list_defaults_to_top_level_tickets
    resp = get("#{base}/tickets", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, LIST

    refute_empty resp.json
    assert(resp.json.all? { |t| t['parent_id'].zero? }, 'sub=all without filters lists top-level tickets')
    assert_equal resp.header('x-total-count'), get("#{base}/tickets", sub: 'all').header('x-total-count')
  end

  def test_sub_lists
    assigned = get("#{base}/tickets", sub: 'assigned', per_page: 100)
    mine     = get("#{base}/tickets", sub: 'my_tickets', per_page: 100)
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
      resp = get("#{base}/tickets", sub: 'created', param => a_ticket[key], per_page: 100)
      assert_status 200, resp
      assert_includes resp.json.map { |t| t['id'] }, a_ticket['id']
      assert(resp.json.all? { |t| t[key] == a_ticket[key] }, "#{param} filter")
    end

    found = get("#{base}/tickets", q: a_ticket['title'].upcase, per_page: 100).json
    assert_includes found.map { |t| t['id'] }, a_ticket['id'], 'q is case-insensitive'
    assert_empty get("#{base}/tickets", q: 'zzz-e2e-no-match').json
  end

  def test_filter_by_assignee
    assignee = created.find { |t| t['assignee'] }&.dig('assignee') or skip('no assigned ticket')

    resp = get("#{base}/tickets", assignee_id: assignee['id'], per_page: 100)
    assert_status 200, resp
    refute_empty resp.json
    assert(resp.json.all? { |t| t.dig('assignee', 'id') == assignee['id'] })

    unassigned = get("#{base}/tickets", assignee_id: 'unassigned', per_page: 100)
    assert_status 200, unassigned
    assert(unassigned.json.all? { |t| t['assignee'].nil? })
  end

  def test_list_paginates
    total = created.size
    skip 'needs at least 2 tickets' if total < 2

    second = get("#{base}/tickets", sub: 'created', per_page: 1, page: 2)
    assert_status 200, second
    assert_equal created[1]['id'], second.json.first['id']
    assert_equal total.to_s, second.header('x-total-pages')
    assert_includes second.header('link').to_s, 'rel="prev"'
  end

  def test_list_rejects_invalid_sub
    %w[recycle_bin bogus].each do |sub|
      resp = get("#{base}/tickets", sub:)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'sub')
      assert_matches_spec resp, :get, LIST
    end
  end

  # --- GET tickets/{ident} -----------------------------------------------

  def test_show_matches_list_row
    resp = get("#{base}/tickets/#{a_ticket['ident']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW

    keys = %w[id ident title state_id ticket_type_id priority_level author assignee]
    assert_equal a_ticket.slice(*keys), resp.json.slice(*keys)
  end

  # Custom fields have no field_key; they must not collapse into one entry
  def test_field_values_are_keyed_by_api_key
    with_values = created.lazy.map { |t| get("#{base}/tickets/#{t['ident']}").json }
                         .find { |t| t['field_values'].any? } or skip('no ticket with field values')

    with_values['field_values'].each do |key, value|
      assert_equal key, value['api_key']
      refute_empty key
    end
  end

  def test_show_unknown_ident
    resp = get("#{base}/tickets/NO-SUCH-E2E")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, SHOW
    assert_error get("#{base}/tickets/NO-SUCH-E2E/children"), 404, 'not_found'
  end

  # --- GET tickets/{ident}/children --------------------------------------

  def test_children_contain_sub_tickets
    child = created.find { |t| t['parent_id'].positive? } or skip('no sub-ticket created by the user')
    parent = get("#{base}/tickets", per_page: 100).json.find { |t| t['id'] == child['parent_id'] } or
             skip('parent of the sub-ticket is not a top-level ticket')

    resp = get("#{base}/tickets/#{parent['ident']}/children", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, CHILDREN
    assert_includes resp.json.map { |t| t['id'] }, child['id']
    assert(resp.json.all? { |t| t['parent_id'] == parent['id'] })
  end

  def test_children_of_leaf_ticket_are_empty
    leaf = created.find { |t| created.none? { |c| c['parent_id'] == t['id'] } && t['parent_id'].positive? } or
           skip('no leaf sub-ticket')

    resp = get("#{base}/tickets/#{leaf['ident']}/children")
    assert_status 200, resp
    assert_empty resp.json
  end

  # --- Metadata ----------------------------------------------------------

  def test_ticket_types_cover_listed_tickets
    resp = get("#{base}/ticket_types")
    assert_status 200, resp
    assert_matches_spec resp, :get, '/teams/{team_namespace}/ticket_types'

    refute_empty resp.json
    assert(resp.json.all? { |t| t['visible'] })
    assert(resp.json.all? { |t| t['fields'].any? { |f| f['field_key'] == 'cf_title' } }, 'every type has a title field')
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
    states = get("#{base}/ticket_states")
    assert_status 200, states
    assert_matches_spec states, :get, '/teams/{team_namespace}/ticket_states'
    refute_empty states.json
    states.json.group_by { |s| s['ticket_state_set_id'] }.each_value do |set|
      serials = set.map { |s| s['serial'] }
      assert_equal serials.sort, serials, 'workflow order within a set'
    end

    type_sets = get("#{base}/ticket_types").json.map { |t| t['ticket_state_set_id'] }.uniq
    assert_empty type_sets - states.json.map { |s| s['ticket_state_set_id'] }, 'every type state set is listed'
  end

  def test_ticket_states_of_one_type
    type = get("#{base}/ticket_types").json.first or flunk('team needs a ticket type')
    resp = get("#{base}/ticket_states", ticket_type_id: type['id'])
    assert_status 200, resp
    refute_empty resp.json
    assert(resp.json.all? { |s| s['ticket_state_set_id'] == type['ticket_state_set_id'] })

    invalid = get("#{base}/ticket_states", ticket_type_id: 999_999_999)
    assert_error invalid, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], invalid.json.dig('error', 'details', 'ticket_type_id')
    assert_matches_spec invalid, :get, '/teams/{team_namespace}/ticket_states'
  end

  def test_ticket_priorities
    priorities = get("#{base}/ticket_priorities")
    assert_status 200, priorities
    assert_matches_spec priorities, :get, '/teams/{team_namespace}/ticket_priorities'
    refute_empty priorities.json
    levels = priorities.json.map { |p| p['level'] }
    assert_equal levels.sort, levels
  end

  def test_labels
    resp = get("#{base}/labels", per_page: 100)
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
      resp = get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_comments_list
    resp = get("#{base}/tickets/#{a_ticket['ident']}/comments")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, COMMENTS
    assert(resp.json.all? { |c| c['parent_id'].nil? }, 'team ticket threads are flat')

    resp = get("#{base}/tickets/NO-SUCH-E2E/comments")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, COMMENTS
  end

  def test_unknown_and_foreign_teams_answer_not_found
    resp = get('/teams/no-such-team-e2e/tickets')
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, LIST
    META.each { |m| assert_error get("/teams/no-such-team-e2e/#{m}"), 404, 'not_found' }

    foreign = ENV['API_E2E_FOREIGN_TEAM'] or skip('API_E2E_FOREIGN_TEAM not set')
    assert_error get("/teams/#{foreign}/tickets"), 404, 'not_found'
  end

  # --- writes ------------------------------------------------------------

  def test_create_update_and_delete_ticket
    with_ticket(description: 'created by e2e') do |ticket, created|
      assert_matches_spec created, :post, LIST
      assert_equal ticket['ident'], created.header('location').to_s.split('/').last
      assert_equal [ a_type['id'], user_path ], [ ticket['ticket_type_id'], ticket.dig('author', 'username') ]

      url = "#{base}/tickets/#{ticket['ident']}"
      patched = patch(url, { title: "#{ticket['title']}-edited" })
      assert_status 200, patched
      assert_matches_spec patched, :patch, SHOW
      assert_equal "#{ticket['title']}-edited", patched.json['title']
      assert_equal 'created by e2e', patched.json['description'], 'keys not sent stay unchanged'

      deleted = delete(url)
      assert_equal 204, deleted.status
      assert_error get(url), 404, 'not_found'
      refute_includes get("#{base}/tickets", q: ticket['title']).json.map { |t| t['id'] }, ticket['id']
    end
  end

  def test_delete_removes_sub_tickets
    with_ticket do |parent|
      child = post("#{base}/tickets", { title: "e2e-child-#{rand(1000)}", ticket_type_id: a_type['id'],
                                        parent_ident: parent['ident'] })
      assert_status 201, child
      assert_equal parent['id'], child.json['parent_id']

      assert_equal 204, delete("#{base}/tickets/#{parent['ident']}").status
      assert_error get("#{base}/tickets/#{child.json['ident']}"), 404, 'not_found'
    end
  end

  def test_create_ticket_validation
    [
      [ { ticket_type_id: a_type['id'] }, 'title' ],
      [ { title: 'e2e-bad' }, 'ticket_type_id' ],
      [ { title: 'e2e-bad', ticket_type_id: 999_999_999 }, 'ticket_type_id' ],
      [ { title: 'e2e-bad', ticket_type_id: a_type['id'], priority_level: 999_999 }, 'priority_level' ],
      [ { title: 'e2e-bad', ticket_type_id: a_type['id'], parent_ident: 'NO-SUCH-E2E' }, 'parent_ident' ],
      [ { title: 'e2e-bad', ticket_type_id: a_type['id'], field_values: { no_such_field: 1 } }, 'field_values.no_such_field' ]
    ].each do |body, key|
      resp = post("#{base}/tickets", body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
      assert_matches_spec resp, :post, LIST
    end

    repo_issue = get("#{base}/ticket_types").json.find { |t| t['type_name'] == 'repo_issue' }
    assert_error post("#{base}/tickets", { title: 'e2e-bad', ticket_type_id: repo_issue['id'] }), 422, 'validation_failed' if repo_issue
  end

  def test_update_ticket_validation
    with_ticket do |ticket|
      url = "#{base}/tickets/#{ticket['ident']}"
      assert_error patch(url, { title: '' }), 422, 'validation_failed'
      assert_error patch(url, { priority_level: 999_999 }), 422, 'validation_failed'
      assert_error patch("#{base}/tickets/NO-SUCH-E2E", { title: 'x' }), 404, 'not_found'
    end
  end

  # Writes are author-only. The empty body changes nothing even if the check
  # regressed; DELETE is not probed on real data.
  def test_update_foreign_ticket_is_forbidden
    foreign = get("#{base}/tickets", per_page: 100).json.find { |t| t.dig('author', 'username') != user_path } or
              skip('no ticket by another user')

    resp = patch("#{base}/tickets/#{foreign['ident']}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, SHOW
  end

  def test_comment_lifecycle
    with_ticket do |ticket|
      url = "#{base}/tickets/#{ticket['ident']}/comments"

      first = post(url, { body: 'e2e comment' })
      assert_status 201, first
      assert_matches_spec first, :post, COMMENTS
      assert_equal [ 'e2e comment', user_path ], [ first.json['body'], first.json.dig('author', 'username') ]
      assert_includes first.header('location').to_s, "/comments/#{first.json['id']}"
      second = post(url, { body: 'e2e second' })
      assert_status 201, second

      list = get(url)
      assert_status 200, list
      assert_equal [ first.json['id'], second.json['id'] ], list.json.map { |c| c['id'] }, 'oldest first'

      edited = patch("#{url}/#{first.json['id']}", { body: 'e2e comment edited' })
      assert_status 200, edited
      assert_matches_spec edited, :patch, COMMENT
      assert_equal 'e2e comment edited', edited.json['body']

      removed = delete("#{url}/#{first.json['id']}")
      assert_equal 204, removed.status
      assert_equal [ second.json['id'] ], get(url).json.map { |c| c['id'] }
    end
  end

  def test_comment_validation
    with_ticket do |ticket|
      url = "#{base}/tickets/#{ticket['ident']}/comments"
      resp = post(url, { body: ' ' })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, COMMENTS

      comment = post(url, { body: 'e2e comment' }).json
      resp = patch("#{url}/#{comment['id']}", { body: '' })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :patch, COMMENT

      resp = patch("#{url}/999999999", { body: 'x' })
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :patch, COMMENT
      resp = delete("#{url}/999999999")
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :delete, COMMENT
    end
  end

  # Only the author edits a comment. The edit carries the original body, so
  # nothing changes even if the check regressed.
  def test_edit_foreign_comment_is_forbidden
    comment = created.lazy.map { |t| [ t, get("#{base}/tickets/#{t['ident']}/comments", per_page: 100).json ] }
                     .flat_map { |t, comments| comments.map { |c| [ t, c ] } }
                     .find { |_, c| c.dig('author', 'username') != user_path }
    skip('no comment by another user on the token owner\'s tickets') unless comment

    ticket, c = comment
    resp = patch("#{base}/tickets/#{ticket['ident']}/comments/#{c['id']}", { body: c['body'] })
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, COMMENT
  end
end
