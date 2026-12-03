require 'test_helper'

class Search::KnowledgeBases::FullTextServiceTest < ActiveSupport::TestCase
  setup do
    @user = IntegrationTests::Fixtures.alice
    @team = IntegrationTests::Fixtures.create_team('itest-kb-search', members: { @user => TeamRole::DEVELOPER })
  end

  def document(title, body = '')
    doc = KnowledgeBases::SpaceService.new(@team, @user)
      .create_document!(name: "#{title} #{SecureRandom.hex(4)}", parent_id: 0)
    doc.update!(body:)
    doc
  end

  def search(q, **options)
    @search = Search::KnowledgeBases::FullTextService.new(team: @team, user: @user, q:, **options)
    @search.call
  end

  test 'multi-word queries match the exact phrase, not scattered words' do
    adjacent  = document('Doc one', 'How MCP works today. The MCP server is unrelated.')
    document('Doc two', 'MCP mentioned elsewhere; many things work later')
    results = search('How MCP works')
    assert_equal [ adjacent.wiki_entry.id ], results.map { |r| r[:entry].id }
    assert_includes results.first[:headline], '<mark>How MCP works</mark>'
    assert_includes results.first[:headline], 'The MCP server', 'lone words outside the phrase stay unmarked'
  end

  test 'snippet is the one plain-text line holding the hits; title hits are marked' do
    doc = document('Zephyr runbook', "# Intro\n\nUnrelated opening line.\n\n| Step | **zephyr** rollout |\n")
    result = search('zephyr').find { |r| r[:entry].id == doc.wiki_entry.id }
    assert_equal 'Step · <mark>zephyr</mark> rollout', result[:headline]
    assert_includes result[:title_html], '<mark>Zephyr</mark>'
  end

  test 'searches body, ranks title first and safely highlights' do
    body = document('Guide', 'quasar <script>alert(1)</script>')
    title = document('Quasar')
    results = search('quasar')
    assert_equal [ title.wiki_entry.id, body.wiki_entry.id ], results.map { |r| r[:entry].id }
    assert_includes results.last[:headline], '<mark>quasar</mark>'
    assert_not_includes results.last[:headline], '<script>'
  end

  test 'rename updates search and recycled documents disappear' do
    doc = document('Old')
    KnowledgeBases::EntryService.new(@team, @user, name: 'Nebula').update_entry(doc.wiki_entry)
    assert_equal [ doc.wiki_entry.id ], search('nebula').map { |r| r[:entry].id }
    doc.wiki_entry.move_to_recycle
    assert_empty search('nebula')
  end

  test 'CJK and stop words fall back to body substrings and enforce prefix boundary' do
    doc = document('Guide', '中文正文 the ' + ' ' * 262144 + 'beyondcapmarker')
    assert_equal doc.wiki_entry.id, search('中文').first[:entry].id
    assert_includes search('the').first[:headline], '<mark>the</mark>'
    assert_empty search('beyondcapmarker')
  end

  test 'paginates documents with a next-page probe and appends name matches once' do
    3.times { document('Pulsar') }
    folder = IntegrationTests::Fixtures.kb_folder(@team, name: 'Pulsar folder', user: @user)
    first = search('pulsar', per_page: 2)
    assert @search.has_more
    assert_equal folder.id, first.last[:entry].id
    assert_equal 'name', first.last[:match]
    second = search('pulsar', per_page: 2, page: 2)
    assert_not @search.has_more
    assert_equal 1, second.length
    assert_empty first.map { |r| r[:entry].id } & second.map { |r| r[:entry].id }
  end

  test 'nonmembers see no results' do
    document('Quasar')
    user = IntegrationTests::Fixtures.create_user('itest-search-outsider')
    assert_empty Search::KnowledgeBases::FullTextService.new(team: @team, user:, q: 'quasar').call
  end

  test 'entry ACL is applied before ranking and pagination' do
    private_doc = document('Quasar private')
    private_doc.wiki_entry.update!(public: WikiEntry::NO_AUTH_AND_NO_AUTH)
    public_doc = document('Guide', 'quasar')
    user = IntegrationTests::Fixtures.create_user('itest-search-reader')
    p1, p2 = TeamRole.permissions_from_actions('general' => { 'wiki' => [ 'read' ] })
    role = @team.team_roles.create!(name: 'Search reader', permissions_1: p1, permissions_2: p2)
    @team.team_members.create!(user:, team_role: role, active: true)
    service = Search::KnowledgeBases::FullTextService.new(team: Team.find(@team.id), user:, q: 'quasar', per_page: 1)
    assert_equal [ public_doc.wiki_entry.id ], service.call.map { |r| r[:entry].id }
    assert_not service.has_more
  end
end
