# frozen_string_literal: true

require 'test_helper'

# S4 of the team full-text search plan: Search::Tickets::FullTextService
# narrows a policy-scoped tickets relation to title + description matches
# (relevance-ordered), and the ticket list services dispatch query modes —
# English fulltext, exact ident input, CJK / stop-word substrings.
class Search::Tickets::FullTextServiceTest < ActiveSupport::TestCase
  setup do
    @user = IntegrationTests::Fixtures.alice
    @team = IntegrationTests::Fixtures.create_team('itest-ticket-fts', members: { @user => TeamRole::DEVELOPER })
  end

  def ticket(title:, description: 'itest fts body', **extra)
    IntegrationTests::Fixtures.ticket(team: @team, user: @user, title:, description:, **extra)
  end

  def visible_scope(user = @user)
    TeamPolicy::Scope.new(user, @team).resolve_tickets
  end

  def search(q, relation = visible_scope, explicit_sort: false)
    Search::Tickets::FullTextService.new(team: @team)
                                    .apply(relation, Search::Query.new(q, ticket: true), explicit_sort:)
  end

  test 'multi-word queries match the exact phrase, not scattered words' do
    adjacent  = ticket(title: 'Notes', description: 'quasar alignment procedure')
    scattered = ticket(title: 'Alignment notes', description: 'quasar captured, alignment later')
    ids = search('quasar alignment').map(&:id)
    assert_includes ids, adjacent.id
    assert_not_includes ids, scattered.id, 'both words present but not adjacent'
  end

  test 'description words match and title hits rank first' do
    in_title = ticket(title: 'Quasar launcher', description: 'unrelated body')
    in_body  = ticket(title: 'Unrelated heading', description: 'quasar alignment procedure')
    assert_equal [ in_title.id, in_body.id ], search('quasar').map(&:id)
    assert_empty search('"phrase that appears nowhere"')
  end

  test 'the search only narrows the relation it is given' do
    mine = ticket(title: 'Quasar compose')
    ticket(title: 'Quasar different type', type_name: 'bug')
    narrowed = search('quasar', visible_scope.where(field_set_id: mine.field_set_id))
    assert_equal [ mine.id ], narrowed.map(&:id)
  end

  test 'an explicit sort survives and relevance only breaks ties' do
    weak   = ticket(title: 'Unrelated', description: 'quasar once')
    strong = ticket(title: 'Quasar quasar headline')
    weak.update_columns(created_at: 2.days.ago)   # newer row, weaker match
    strong.update_columns(created_at: 3.days.ago)
    assert_equal [ strong.id, weak.id ], search('quasar').map(&:id), 'relevance by default'
    by_age = search('quasar', visible_scope.order('tickets.created_at DESC'), explicit_sort: true)
    assert_equal [ weak.id, strong.id ], by_age.map(&:id)
  end

  test 'tickets outside the caller visibility stay hidden' do
    public_repo  = IntegrationTests::Fixtures.create_repo(@team, path: 'fts-public', visibility: 'public', user: IntegrationTests::Fixtures.administrator)
    private_repo = IntegrationTests::Fixtures.create_repo(@team, path: 'fts-private')
    visible = ticket(title: 'Quasar open', type_name: 'issue', repo_id: public_repo.id)
    hidden  = ticket(title: 'Quasar closed', type_name: 'issue', repo_id: private_repo.id)

    # The developer sees both — the snapshot indexes both repos' tickets
    assert_equal [ hidden.id, visible.id ].sort, search('quasar').map(&:id).sort

    # A role that reads tickets but only public repos sees just the public one
    reader = IntegrationTests::Fixtures.create_user('itest-fts-reader')
    p1, p2 = TeamRole.permissions_from_actions('general' => { 'ticket' => %w[read] })
    role = TeamRole.create!(team: @team, name: "Fts ticket reader #{SecureRandom.hex(3)}",
                            permissions_1: p1, permissions_2: p2)
    @team.team_members.create!(user_id: reader.id, role_id: role.id, active: true)
    ids = search('quasar', visible_scope(reader)).map(&:id)
    assert_includes ids, visible.id
    assert_not_includes ids, hidden.id
  end

  test 'soft-deleted tickets stay out of the results' do
    gone = ticket(title: 'Quasar gone')
    gone.update_columns(deleted_at: Time.current)
    keep = ticket(title: 'Quasar stays')
    assert_equal [ keep.id ], search('quasar').map(&:id)
  end

  test 'the dashboard list dispatches fulltext, ident and CJK queries' do
    by_ident = ticket(title: 'Ident lookup')
    assert_includes dashboard(q: by_ident.ident).map(&:id), by_ident.id, 'ident queries reach idents'

    english = ticket(title: 'Plain heading', description: 'kaleidoscope drift')
    assert_includes dashboard(q: 'kaleidoscope').map(&:id), english.id, 'fulltext reaches descriptions'

    cjk_title = ticket(title: '部署手册', description: 'deployment runbook')
    assert_includes dashboard(q: '部署').map(&:id), cjk_title.id, 'CJK falls back to title substrings'
    ticket(title: 'Plain CJK body case', description: '线上部署记录')
    assert_empty dashboard(q: '线上'), 'CJK never searches descriptions in v1'
  end

  test 'an ident in the search box finds exactly that ticket' do
    target = ticket(title: 'Exact ident target')
    key, number = Ticket.parse_ident(target.ident)
    longer = ticket(title: 'Longer number sibling')
    longer.update_columns(ident_iid: "#{number}0".to_i)
    # The number is unique only within a type: another type's ticket with
    # the same number is a different ident
    other_type = ticket(title: 'Same number, other type', type_name: 'bug')
    other_type.update_columns(ident_iid: number)
    mentions = ticket(title: "Mentions #{target.ident} in its title")

    [ target.ident, target.ident.downcase, "##{target.ident}", " #{target.ident} " ].each do |q|
      assert_equal [ target.id ], dashboard(q:).map(&:id), "#{q.inspect} is an exact lookup"
    end
    assert_equal [ other_type.id ], dashboard(q: other_type.ident).map(&:id)
    assert_not_includes dashboard(q: "##{number}").map(&:id), other_type.id, 'a number alone is no ident lookup'
    assert_empty dashboard(q: "#{key}-#{number + 1_000_000}"), 'an unknown ident finds nothing'

    # Unique within a team: the same ident names another ticket in another team
    other_team = IntegrationTests::Fixtures.create_team('itest-ticket-fts-other', members: { @user => TeamRole::DEVELOPER })
    elsewhere = IntegrationTests::Fixtures.ticket(team: other_team, user: @user, title: 'Elsewhere')
    elsewhere.update_columns(ident_iid: number)
    assert_equal [ target.id ], Ticket.where_team_ident(@team, target.ident).map(&:id)
    assert_equal [ elsewhere.id ], Ticket.where_team_ident(other_team, target.ident).map(&:id)
    assert_includes dashboard(q: 'Mentions').map(&:id), mentions.id, 'other text is still a text search'
  end

  private

  def dashboard(q:)
    Tickets::DashboardListService.new(@team, @user, { q:, per_page: 100 }).call
  end
end
