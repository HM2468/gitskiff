# frozen_string_literal: true

require_relative '../../test_helper'

# Tickets linked from pull requests: which tickets a repository's pull
# requests may link (the active tickets bound to it), which links a viewer
# sees, the full-set sync behind the sidebar dropdown and the API, and the
# Web JSON endpoints of the PR "Linked tickets" dropdown and the ticket
# "Repository" dropdown. Cases are non-transactional, so every case that
# changes links opens a pull request of its own and never asserts on totals.
class PullRequestTicketLinksIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:repo)       { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pr-links') }
  shared_fixture(:other_repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pr-links-other') }
  shared_fixture(:pull)       { IntegrationTests::Fixtures.pull_request(repo) }
  shared_fixture(:outsider)   { IntegrationTests::Fixtures.create_user('itest-pr-links-out') }

  # An issue of carol's private personal repository: alice cannot read it
  shared_fixture(:private_issue) do
    repo    = IntegrationTests::Fixtures.create_repo(carol, path: 'itest-pr-links-private', user: carol)
    created = api_post("#{repo_url(repo.path_with_namespace)}/issues", { title: 'itest private issue' }, token: token_for(carol))
    assert_status 201, created
    Ticket.find(created.json['id'])
  end

  # A team ticket (feature type); bound to a repository of the team with repo:
  def ticket(repo: nil, title: 'itest pr link ticket', **extra)
    extra[:repo_id] = repo.id if repo
    IntegrationTests::Fixtures.ticket(team: demo_team, title:, **extra)
  end

  # A resolved state of the feature type (tickets are created open)
  def resolved_state_id
    IntegrationTests::Fixtures.ticket_type(demo_team, 'feature').ticket_states.phase_resolved.first!.id
  end

  def fresh_pull
    IntegrationTests::Fixtures.pull_request(repo, title: "itest links #{SecureRandom.hex(3)}")
  end

  def bind(ticket, repo)
    Tickets::UpdateService.new(demo_team, alice, { id: ticket.id, ticket: { repo_id: repo.id } }).call
  end

  # --- linkable tickets -----------------------------------------------------

  def test_linkable_tickets_are_the_active_tickets_bound_to_the_repo
    bound     = ticket(repo:)
    unbound   = ticket
    elsewhere = ticket(repo: other_repo)
    recycled  = ticket(repo:)
    recycled.soft_delete!(alice.id)
    ids = [ bound, unbound, elsewhere, recycled ].map(&:id)

    assert_equal [ bound.id ], PullRequest.linkable_tickets_for(repo, alice).where(id: ids).ids
    assert_equal [ bound.id ], pull.linkable_tickets(alice).where(id: ids).ids
    assert_equal [ elsewhere.id ], PullRequest.linkable_tickets_for(other_repo, alice).where(id: ids).ids
    assert_equal [ elsewhere.id ], PullRequest.linkable_tickets_for(other_repo, carol).where(id: ids).ids,
                 'a team member links through the team role'
  end

  def test_linkable_tickets_follow_the_repository_read_permission
    bound       = ticket(repo:)
    public_repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pr-links-public', visibility: 'public')
    public      = ticket(repo: public_repo)

    # Without a user only a public repository offers its tickets, to anyone
    assert_equal [], PullRequest.linkable_tickets_for(repo, nil).where(id: bound.id).ids
    assert_equal [ public.id ], PullRequest.linkable_tickets_for(public_repo, nil).where(id: public.id).ids
    # A stranger to the team goes through the repository permission: none for a private one
    assert_equal [], PullRequest.linkable_tickets_for(repo, outsider).where(id: bound.id).ids
    assert_equal [ public.id ], PullRequest.linkable_tickets_for(public_repo, outsider).where(id: public.id).ids
    # Personal repositories have no team: their owner, nobody else
    private_repo = private_issue.repo
    assert_equal [ private_issue.id ], PullRequest.linkable_tickets_for(private_repo, carol).where(id: private_issue.id).ids
    assert_equal [], PullRequest.linkable_tickets_for(private_repo, alice).where(id: private_issue.id).ids
  end

  # --- readable links ---------------------------------------------------------

  def test_readable_links_skip_recycled_tickets_and_list_open_ones_first
    pull     = fresh_pull
    open     = ticket(repo:)
    finished = ticket(repo:, state_id: resolved_state_id)
    recycled = ticket(repo:)
    [ recycled, finished, open ].each { |t| pull.add_relate_ticket_by_id(t.id, alice) }
    recycled.soft_delete!(alice.id)

    assert_equal [ open.id, finished.id ], pull.readable_related_tickets(alice).map(&:id)
    assert_equal [], pull.readable_related_tickets(nil).map(&:id)
  end

  def test_readable_links_hide_tickets_the_viewer_cannot_read
    pull  = fresh_pull
    bound = ticket(repo:)
    [ bound, private_issue ].each { |t| pull.add_relate_ticket_by_id(t.id, carol) }

    assert_equal [ bound.id ], pull.readable_related_tickets(alice).map(&:id)
    assert_equal [ bound.id, private_issue.id ].sort, pull.related_ticket_ids.sort, 'the link itself stays'
  end

  # --- full-set sync ----------------------------------------------------------

  def test_sync_replaces_the_visible_links_and_keeps_hidden_ones
    pull   = fresh_pull
    first  = ticket(repo:)
    second = ticket(repo:)

    assert pull.sync_related_tickets([ first.id, second.id.to_s, second.id ], alice)
    assert_equal [ first.id, second.id ].sort, pull.related_ticket_ids.sort

    # The same set: nothing happens
    refute pull.sync_related_tickets([ second.id, first.id ], alice)

    # A full set: a linked ticket left out is unlinked
    assert pull.sync_related_tickets([ second.id ], alice)
    assert_equal [ second.id ], pull.related_ticket_ids

    # An id the user may not link is ignored, the visible links stay
    elsewhere = ticket(repo: other_repo)
    refute pull.sync_related_tickets([ second.id, elsewhere.id ], alice)
    assert_equal [ second.id ], pull.related_ticket_ids

    # A link to a ticket the user cannot read is out of reach: it survives the
    # sync of the visible tickets and is never counted as a change
    pull.add_relate_ticket_by_id(private_issue.id, carol)
    assert_equal [ second.id, private_issue.id ].sort, pull.related_ticket_ids.sort
    assert pull.sync_related_tickets([], alice)
    assert_equal [ private_issue.id ], pull.related_ticket_ids
    refute pull.sync_related_tickets([], alice)
  end

  def test_a_linked_ticket_bound_elsewhere_stays_removable_but_not_linkable
    pull   = fresh_pull
    ticket = ticket(repo:)
    pull.add_relate_ticket_by_id(ticket.id, alice)

    assert bind(ticket, other_repo).success?
    assert_equal [ ticket.id ], pull.readable_related_tickets(alice).map(&:id), 'still listed while linked'

    refute pull.sync_related_tickets([ ticket.id ], alice), 'kept while it is in the set'
    assert_equal [ ticket.id ], pull.related_ticket_ids

    assert pull.sync_related_tickets([], alice)
    assert_equal [], pull.related_ticket_ids
    refute pull.sync_related_tickets([ ticket.id ], alice), 'no longer linkable once unlinked'
    assert_equal [], pull.related_ticket_ids
  end

  # The loaded association is stale after a sync; related_ticket_ids reads
  # the table, so the Web controller's before / after comparison holds
  def test_related_ticket_ids_reads_the_table_after_the_links_were_loaded
    pull   = fresh_pull
    ticket = ticket(repo:)
    pull.add_relate_ticket_by_id(ticket.id, alice)
    pull.readable_related_tickets(alice)

    assert pull.related_tickets.loaded?
    assert_equal [ ticket.id ], pull.related_ticket_ids

    assert pull.sync_related_tickets([], alice)
    assert_equal [], pull.related_ticket_ids
    assert_equal [ ticket.id ], pull.related_tickets.target.map(&:id), 'the loaded list is what it was'
  end

  def test_a_pr_link_needs_an_existing_pull_request
    ticket = ticket(repo:)
    link   = TicketLink.new(source_type: TicketLink::SOURCE_PULL_REQUEST, ticket_id: 999_999_999,
                            target_id: ticket.id, actor: alice)
    assert_not link.valid?
    assert_includes link.errors[:pull_request], 'must exist'

    link.ticket_id = pull.id
    assert link.valid?
    link.save!
    assert_equal pull, link.pull_request
    assert_equal [ pull ], ticket.reload.linked_pull_requests
  end

  # --- Web JSON endpoints -----------------------------------------------------

  def candidates(q: nil)
    get repo_pull_request_ticket_candidates_path(team_path, repo.path), params: { q: }.compact,
                                                             headers: { 'Accept' => 'application/json' }
    assert_response :success
    JSON.parse(response.body)
  end

  def test_ticket_candidates_offer_the_linkable_tickets_with_open_ones_first
    sign_in alice
    token    = SecureRandom.hex(4)
    open     = ticket(repo:, title: "itest #{token} open")
    finished = ticket(repo:, title: "itest #{token} finished", state_id: resolved_state_id)
    ticket(title: "itest #{token} unbound")                       # not bound to the repository
    ticket(repo: other_repo, title: "itest #{token} elsewhere")   # another repository's ticket
    ticket(repo:, title: "itest #{token} recycled").soft_delete!(alice.id)

    body = candidates(q: token)
    assert_equal [ open.id, finished.id ], body['items'].map { |item| item['id'] },
                 'bound tickets only, open ones first; unbound, other-repo and recycled ones stay out'
    assert_equal 2, body['total']

    item = body['items'].first
    assert_equal %w[finished html_url id ident phase title], item.keys.sort
    assert_equal open.ident, item['ident']
    assert_equal open.title, item['title']
    assert_equal 'not_started', item['phase']
    refute item['finished']
    assert_equal team_ticket_show_path(team_path, open.id), item['html_url']

    last = body['items'].last
    assert_equal 'resolved', last['phase']
    assert last['finished']

    # ident prefix and title substring both match
    assert_equal [ open.id ], candidates(q: open.ident)['items'].map { |i| i['id'] }
    assert_equal [ finished.id ], candidates(q: "#{token} finished")['items'].map { |i| i['id'] }
  end

  def test_ticket_candidates_need_access_to_the_repository
    sign_in outsider
    get repo_pull_request_ticket_candidates_path(team_path, repo.path), headers: { 'Accept' => 'application/json' }
    assert_includes [ 403, 404 ], response.status
  end

  def test_update_repo_binds_a_team_ticket_to_a_team_repository
    sign_in alice
    ticket = self.ticket

    put team_ticket_update_repo_path(team_path, ticket.id), params: { ticket: { repo_id: repo.id } },
                                                            headers: { 'Accept' => 'application/json' }
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal repo.id, body.dig('ticket', 'repo_id')
    assert_equal repo.id, ticket.reload.repo_id
    assert_includes body['message'], repo.name_with_namespace
    assert_includes PullRequest.linkable_tickets_for(repo, alice).where(id: ticket.id).ids, ticket.id

    # Blank clears the binding
    put team_ticket_update_repo_path(team_path, ticket.id), params: { ticket: { repo_id: 0 } },
                                                            headers: { 'Accept' => 'application/json' }
    assert_response :success
    assert_equal 0, ticket.reload.repo_id
    assert_empty PullRequest.linkable_tickets_for(repo, alice).where(id: ticket.id).ids

    # Only a repository of the team: another team's / personal / unknown ids are refused
    [ private_issue.repo_id, 999_999_999 ].each do |repo_id|
      put team_ticket_update_repo_path(team_path, ticket.id), params: { ticket: { repo_id: } },
                                                              headers: { 'Accept' => 'application/json' }
      assert_response :unprocessable_entity
      assert JSON.parse(response.body)['error'].present?
      assert_equal 0, ticket.reload.repo_id
    end
  end

  # Linking and unlinking is Repo Maintainer's on every repository the change
  # touches (RepoPolicy#bind_ticket!); the level is max(team role, repo_members
  # grant). carol is a team Developer; an explicit Maintainer grant on a
  # repository of her own raises her there — she unlinks from it, but links
  # nothing into `other_repo`, where she stays Developer: neither a fresh
  # binding nor a move out of her repository
  def test_update_repo_needs_repo_maintainer_on_every_repository_touched
    granted = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pr-links-granted')
    granted.repo_members.create!(user: carol, access_level: :maintainer, invited_by: alice)
    assert_equal RepoMember::MAINTAINER, carol.reload.repo_access_level(granted)
    assert_equal RepoMember::DEVELOPER, carol.repo_access_level(other_repo)

    sign_in carol
    unbound = ticket
    put team_ticket_update_repo_path(team_path, unbound.id), params: { ticket: { repo_id: other_repo.id } },
                                                               headers: { 'Accept' => 'application/json' }
    assert_response :forbidden
    assert_equal 0, unbound.reload.repo_id

    bound = ticket(repo: granted)
    put team_ticket_update_repo_path(team_path, bound.id), params: { ticket: { repo_id: other_repo.id } },
                                                             headers: { 'Accept' => 'application/json' }
    assert_response :forbidden, 'moving the ticket joins other_repo, where she is no maintainer'
    assert_equal granted.id, bound.reload.repo_id

    put team_ticket_update_repo_path(team_path, bound.id), params: { ticket: { repo_id: 0 } },
                                                             headers: { 'Accept' => 'application/json' }
    assert_response :success, 'unlinks from the repository she is Maintainer of'
    assert_equal 0, bound.reload.repo_id
  end

  # --- Web sidebar update -------------------------------------------------------

  # The body the ticket_select Stimulus controller sends: form encoded,
  # _method=patch, the full linked set as pull_request[related_ticket_ids][]
  def sidebar_sync(pull, ids)
    patch repo_pull_request_path(team_path, repo.path, pull.iid), params: { pull_request: { related_ticket_ids: ids } },
                                                                         headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
    assert_response :success
  end

  def test_sidebar_update_replaces_the_rows_and_flashes_the_change
    sign_in alice
    pull   = fresh_pull
    ticket = ticket(repo:)

    sidebar_sync(pull, [ ticket.id.to_s ])
    assert_equal [ ticket.id ], pull.related_ticket_ids
    assert_select 'turbo-stream[action="replace"][target="pr_linked_ticket_rows"] a', text: /#{ticket.ident}/
    assert_select 'turbo-stream[action="flash"][type="notice"][message*=?]', ticket.ident

    # The same set: the rows again, no flash
    sidebar_sync(pull, [ ticket.id.to_s ])
    assert_select 'turbo-stream[action="replace"][target="pr_linked_ticket_rows"] a', text: /#{ticket.ident}/
    assert_select 'turbo-stream[action="flash"]', count: 0

    # An empty set arrives as one blank id and unlinks everything
    sidebar_sync(pull, [ '' ])
    assert_equal [], pull.related_ticket_ids
    assert_select 'turbo-stream[action="replace"][target="pr_linked_ticket_rows"] a', text: /#{ticket.ident}/, count: 0
    assert_select 'turbo-stream[action="flash"][type="notice"][message*=?]', ticket.ident
  end

  def test_sidebar_update_ignores_an_unlinkable_ticket
    sign_in alice
    pull      = fresh_pull
    elsewhere = ticket(repo: other_repo)

    sidebar_sync(pull, [ elsewhere.id.to_s ])
    assert_equal [], pull.related_ticket_ids
    assert_select 'turbo-stream[action="replace"][target="pr_linked_ticket_rows"]'
    assert_select 'turbo-stream[action="flash"]', count: 0
  end
end
