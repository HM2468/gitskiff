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

  test 'searches body, ranks title first and safely highlights' do
    body = document('Guide', '<script>quasar</script>')
    title = document('Quasar')
    results = search('quasar')
    assert_equal [title.wiki_entry.id, body.wiki_entry.id], results.map { |r| r[:entry].id }
    assert_includes results.last[:headline], '<mark>quasar</mark>'
    assert_not_includes results.last[:headline], '<script>'
  end

  test 'rename updates search and recycled documents disappear' do
    doc = document('Old')
    KnowledgeBases::EntryService.new(@team, @user, name: 'Nebula').update_entry(doc.wiki_entry)
    assert_equal [doc.wiki_entry.id], search('nebula').map { |r| r[:entry].id }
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
end
