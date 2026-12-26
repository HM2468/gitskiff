# frozen_string_literal: true

require_relative '../../test_helper'

# The user home Web pages: my tickets, my pull requests, the in-app API docs
# and inbox mute / unmute. The class owns its users, team and repo, so the
# list rows and tab counts only hold what the cases built here.
#
#   owner    - whose lists are checked (developer in the team)
#   listener - receives the inbox notifications of the mute case
class HomePagesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:owner) { IntegrationTests::Fixtures.create_user('itest-home') }
  shared_fixture(:listener) { IntegrationTests::Fixtures.create_user('itest-home-listener') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-home', members: { owner => TeamRole::DEVELOPER, alice => TeamRole::DEVELOPER,
                               listener => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(team, path: 'itest-home', user: administrator) }

  # owner: one open and one closed ticket of their own; alice: one assigned
  # to owner and one owner has nothing to do with
  shared_fixture(:tickets) do
    owner_token = token_for(owner)
    mine_open   = create_ticket('mine-open', token: owner_token)
    mine_closed = create_ticket('mine-closed', token: owner_token)
    close_ticket(mine_closed, token: owner_token)
    { mine_open:, mine_closed:, assigned: create_ticket('assigned', assignee_id: owner.id),
      other: create_ticket('other') }
  end

  # owner: one open and one closed PR; alice: one asking owner for review and
  # one owner is not part of
  shared_fixture(:pulls) do
    mine_open   = IntegrationTests::Fixtures.pull_request(repo, title: "itest home mine-open #{SecureRandom.hex(3)}", user: owner)
    mine_closed = IntegrationTests::Fixtures.pull_request(repo, title: "itest home mine-closed #{SecureRandom.hex(3)}", user: owner)
    closed = api_patch("#{repo_url(repo.path_with_namespace)}/pulls/#{mine_closed.iid}", { state: 'closed' },
                       token: token_for(owner))
    assert_status 200, closed
    { mine_open:, mine_closed:,
      review: IntegrationTests::Fixtures.pull_request(repo, title: "itest home review #{SecureRandom.hex(3)}",
                                                            reviewers: [ owner ]),
      other: IntegrationTests::Fixtures.pull_request(repo, title: "itest home other #{SecureRandom.hex(3)}") }
  end

  def team_base = "/teams/#{team.path}"
  def home = "/#{owner.username}/home"

  def ticket_type
    @ticket_type ||= team.ticket_types.find_by!(type_name: 'issue')
  end

  def create_ticket(label, token: token_for(alice), **attrs)
    resp = api_post("#{team_base}/tickets",
                    { title: "itest home #{label} #{SecureRandom.hex(3)}", ticket_type_id: ticket_type.id }.merge(attrs),
                    token:)
    assert_status 201, resp
    resp.json
  end

  def close_ticket(ticket, token:)
    states = api_get("#{team_base}/ticket_states", token:, ticket_type_id: ticket['ticket_type_id']).json
    closed = states.find { |s| s['phase'] == 'resolved' } or flunk('the issue type has a resolved state')
    resp = api_patch("#{team_base}/tickets/#{ticket['ident']}", { state_id: closed['id'] }, token:)
    assert_status 200, resp
  end

  def change_ticket_state(ticket)
    states = api_get("#{team_base}/ticket_states", ticket_type_id: ticket['ticket_type_id']).json
    current = Ticket.find(ticket['id']).state_id
    other = states.find { |s| s['id'] != current } or flunk('the issue type has more than one state')
    assert_status 200, api_patch("#{team_base}/tickets/#{ticket['ident']}", { state_id: other['id'] }, token: token_for(alice))
  end

  # { status => count } of the status filter's options, the ones with a count
  def status_filter_counts
    Nokogiri::HTML(response.body).css('main a.dropdown-item').filter_map do |link|
      label, count = link.css('span')
      next unless label && count

      [ Rack::Utils.parse_query(URI(link['href']).query).fetch('status'), count.text.to_i ]
    end.to_h
  end

  def assert_lists(included, excluded)
    included.each { |title| assert_includes response.body, ERB::Util.html_escape(title) }
    excluded.each { |title| refute_includes response.body, ERB::Util.html_escape(title) }
  end

  # --- my tickets ----------------------------------------------------------------

  def test_my_tickets_scopes_statuses_and_counts
    mine_open, mine_closed, assigned, other = tickets.values_at(:mine_open, :mine_closed, :assigned, :other).map { |t| t['title'] }
    sign_in owner

    get "#{home}/tickets"
    assert_response :success
    assert_lists [ mine_open ], [ mine_closed, assigned, other ]
    assert_equal({ 'unfinished' => 1, 'finished' => 1, 'all' => 2 }, status_filter_counts)

    get "#{home}/tickets", params: { status: 'finished' }
    assert_lists [ mine_closed ], [ mine_open, assigned, other ]

    get "#{home}/tickets", params: { status: 'all', search: 'mine-closed' }
    assert_lists [ mine_closed ], [ mine_open ]

    get "#{home}/tickets", params: { scope: 'collaborating' }
    assert_response :success
    assert_lists [ assigned ], [ mine_open, mine_closed, other ]
    assert_equal({ 'unfinished' => 1, 'finished' => 0, 'all' => 1 }, status_filter_counts)

    get "#{home}/tickets", params: { scope: 'involved' }
    assert_response :not_found, 'the Web page offers created / collaborating only'
    get "#{home}/tickets", params: { status: 'archived' }
    assert_response :not_found
  end

  def test_my_tickets_sort_and_paging
    mine_open, mine_closed = tickets.values_at(:mine_open, :mine_closed).map { |t| t['title'] }
    sign_in owner

    get "#{home}/tickets", params: { status: 'all', sort: 'oldest' }
    assert_response :success
    assert_operator response.body.index(ERB::Util.html_escape(mine_open)), :<,
                     response.body.index(ERB::Util.html_escape(mine_closed)), 'oldest sorts by created_at ascending'

    get "#{home}/tickets", params: { status: 'all', sort: 'newest' }
    assert_response :success
    assert_operator response.body.index(ERB::Util.html_escape(mine_closed)), :<,
                     response.body.index(ERB::Util.html_escape(mine_open)), 'newest sorts by created_at descending'

    get "#{home}/tickets", params: { status: 'all', sort: 'oldest', per_page: 1 }
    assert_response :success
    assert_lists [ mine_open ], [ mine_closed ]

    get "#{home}/tickets", params: { status: 'all', sort: 'oldest', per_page: 1, page: 2 }
    assert_response :success
    assert_lists [ mine_closed ], [ mine_open ]
  end

  # --- my pull requests ------------------------------------------------------------

  def test_my_pull_requests_scopes_statuses_and_counts
    mine_open, mine_closed, review, other = pulls.values_at(:mine_open, :mine_closed, :review, :other).map(&:title)
    sign_in owner

    get "#{home}/pull_requests"
    assert_response :success
    assert_lists [ mine_open ], [ mine_closed, review, other ]
    assert_equal({ 'open' => 1, 'merged' => 0, 'closed' => 1, 'all' => 2 }, status_filter_counts)

    get "#{home}/pull_requests", params: { status: 'closed' }
    assert_lists [ mine_closed ], [ mine_open, review, other ]

    get "#{home}/pull_requests", params: { status: 'all', search: 'mine-closed' }
    assert_lists [ mine_closed ], [ mine_open ]

    get "#{home}/pull_requests", params: { scope: 'review-by-me' }
    assert_response :success
    assert_lists [ review ], [ mine_open, mine_closed, other ]
    assert_equal({ 'open' => 1, 'merged' => 0, 'closed' => 0, 'all' => 1 }, status_filter_counts)

    get "#{home}/pull_requests", params: { scope: 'assigned' }
    assert_response :not_found
  end

  def test_my_pull_requests_sort_and_paging
    mine_open, mine_closed = pulls.values_at(:mine_open, :mine_closed).map(&:title)
    sign_in owner

    get "#{home}/pull_requests", params: { status: 'all', sort: 'created_at asc' }
    assert_response :success
    assert_operator response.body.index(ERB::Util.html_escape(mine_open)), :<,
                     response.body.index(ERB::Util.html_escape(mine_closed)), 'created_at asc sorts oldest first'

    get "#{home}/pull_requests", params: { status: 'all', sort: 'created_at desc' }
    assert_response :success
    assert_operator response.body.index(ERB::Util.html_escape(mine_closed)), :<,
                     response.body.index(ERB::Util.html_escape(mine_open)), 'created_at desc sorts newest first'

    get "#{home}/pull_requests", params: { status: 'all', sort: 'created_at asc', per_page: 1 }
    assert_response :success
    assert_lists [ mine_open ], [ mine_closed ]

    get "#{home}/pull_requests", params: { status: 'all', sort: 'created_at asc', per_page: 1, page: 2 }
    assert_response :success
    assert_lists [ mine_closed ], [ mine_open ]
  end

  # --- API docs --------------------------------------------------------------------

  def test_api_docs_overview_and_tag_tabs
    doc = OpenapiDocument.fetch('v2')
    tag = doc['tags'].map { |t| t['name'] }.find { |name| name == 'Pull requests' } ||
          flunk('the OpenAPI document has a Pull requests tag')
    sign_in owner

    get "/api_docs"
    assert_response :success
    page = Nokogiri::HTML(response.body)
    assert_empty page.css('[data-controller="api-docs"]'), 'the overview tab has no Swagger UI'
    # Its four examples are highlighted by language, none rejected by its lexer
    assert_equal 4, page.css('.code-block pre.highlight').size
    assert_empty page.css('.code-block pre.highlight span.err'), 'an overview example its lexer rejects'
    assert_equal %w[bash yaml http http], page.css('.code-block .code-block-label').map { |label| label.text.strip }
    doc['tags'].each do |t|
      refute_empty page.css(%(a[href="/api_docs?tag=#{t['name'].parameterize}"])), "no tab for #{t['name']}"
      assert_includes page.css('dl dd').map(&:text), t['description'] if t['description'].present?
    end

    get "/api_docs", params: { tag: tag.parameterize }
    assert_response :success
    spec = JSON.parse(Nokogiri::HTML(response.body).at_css('[data-controller="api-docs"]')['data-api-docs-spec-value'])
    expected = doc['paths'].select { |_, item| item.values.any? { |op| op.is_a?(Hash) && op['tags']&.include?(tag) } }.keys
    assert_equal expected.sort, spec['paths'].keys.sort
    spec['paths'].each_value do |item|
      item.each_value { |op| assert_includes op['tags'], tag }
    end
    assert_equal [ tag ], spec['tags'].map { |t| t['name'] }
    refute spec['tags'].first.key?('description'), 'tag descriptions appear only on the Info tab'
    assert_equal "#{request.base_url}/api/v2", spec.dig('servers', 0, 'url')

    get "/api_docs", params: { tag: 'no-such-tag' }
    assert_response :success
    assert_empty Nokogiri::HTML(response.body).css('[data-controller="api-docs"]'), 'an unknown tag falls back to the overview'

    get "#{home}/api_docs", params: { tag: tag.parameterize }
    assert_response :moved_permanently
    assert_redirected_to "/api_docs?tag=#{tag.parameterize}"
  end

  # --- inbox mute ------------------------------------------------------------------

  def test_muted_thread_stops_taking_new_events_until_unmuted
    ticket = create_ticket('mute', assignee_id: listener.id)
    created = NotifyEvent.find_by!(event_key: 'ticket.created', subject_type: 'Ticket', subject_id: ticket['id'].to_s)
    thread = NotifyDelivery.find_by!(notify_event: created, channel: 'database', recipient: listener)
    refute thread.inbox_read?

    sign_in listener
    patch "/#{listener.username}/home/inbox/#{thread.id}/mute", params: { muted: '1' }
    assert_redirected_to "/#{listener.username}/home/inbox"
    assert thread.reload.inbox_muted?
    assert thread.inbox_read?, 'muting marks the thread read'

    change_ticket_state(ticket)
    assert_equal created.id, thread.reload.notify_event_id, 'a muted thread keeps its event'
    assert thread.inbox_read?
    skipped = NotifyDelivery.where(channel: 'database', recipient: listener).where.not(id: thread.id)
                            .joins(:notify_event).where(notify_events: { subject_type: 'Ticket', subject_id: ticket['id'].to_s })
    assert skipped.exists?, 'the new event got a delivery row'
    assert(skipped.all?(&:skipped?), 'and it was skipped, not shown')

    patch "/#{listener.username}/home/inbox/#{thread.id}/mute", params: { muted: '0' }
    assert_response :see_other
    refute thread.reload.inbox_muted?

    change_ticket_state(ticket)
    thread.reload
    refute_equal created.id, thread.notify_event_id, 'an unmuted thread takes the new event'
    refute thread.inbox_read?

    sign_in owner
    patch "/#{listener.username}/home/inbox/#{thread.id}/mute", params: { muted: '1' }
    assert_response :forbidden
    patch "#{home}/inbox/#{thread.id}/mute", params: { muted: '1' }
    assert_response :not_found, "another user's thread is not found in your inbox"
    refute thread.reload.inbox_muted?
  end

  # --- access ----------------------------------------------------------------------

  def test_home_opens_workspaces_with_the_first_rail_item_selected
    sign_in owner

    get home
    assert_redirected_to "/#{owner.username}/workspaces"
    follow_redirect!

    assert_response :success
    assert_select '#gs-namespace-sidebar nav > a:first-child[data-flyout-menu-tooltip-only][aria-current="page"][href=?]',
                  "/#{owner.username}/workspaces"
    assert_select 'main a[href=?]', "#{home}/repos"
    assert_select 'main a[href=?]', "/#{team.complete_path.presence || team.path}/activities"
  end

  def test_home_pages_are_private_to_their_owner
    pages = %w[tickets pull_requests]
    get '/api_docs'
    assert_redirected_to '/login', 'api_docs needs a login'
    pages.each do |page|
      get "#{home}/#{page}"
      assert_redirected_to '/login', "#{page} needs a login"
    end

    sign_in listener
    pages.each do |page|
      get "#{home}/#{page}"
      assert_response :forbidden, "#{page} of another user"
    end
    get "#{home}/api_docs"
    assert_response :moved_permanently
    assert_redirected_to '/api_docs', 'the old address leads to the viewer\'s own API docs'
    get '/no-such-user-itest/home/tickets'
    assert_response :not_found
  end
end
