require 'test_helper'

class Search::QueryTest < ActiveSupport::TestCase
  test 'classifies blank, ident, CJK and PostgreSQL queries' do
    { '' => :none, '  ' => :none, 'the' => :substring, '--' => :substring,
      '中文' => :substring, '部署 docker' => :substring,
      '"running dogs"' => :fulltext, '-exclude' => :fulltext,
      'cat OR dog' => :fulltext }.each do |text, mode|
      assert_equal mode, Search::Query.new(text).mode, text.inspect
    end
    # A number alone names no ticket (it is unique only within a type)
    assert_not_equal :ident, Search::Query.new('#123', ticket: true).mode
    assert_equal :ident, Search::Query.new('TEAM-123', ticket: true).mode
    assert_equal :ident, Search::Query.new('issue-12', ticket: true).mode
    assert_equal :ident, Search::Query.new('#TEAM-123', ticket: true).mode
    # A bare type key is a word search, not an ident (API, UI, … are words too)
    assert_equal :fulltext, Search::Query.new('ISSUE', ticket: true).mode
    # Not an ident shape: the key is one letter or longer than five characters
    assert_equal :fulltext, Search::Query.new('ABCDEFG-1', ticket: true).mode
    # Leading and trailing blanks are dropped, inner ones kept
    assert_equal :ident, Search::Query.new('  ISSUE-12 ', ticket: true).mode
    assert_equal 'deploy  server', Search::Query.new(' deploy  server  ').text
    assert_equal 200, Search::Query.new('a' * 300).text.length
  end

  test 'escapes substring wildcard characters' do
    assert_equal '%中\\%\\_%', Search::Query.new('中%_').pattern
  end

  test 'builds an exact-phrase tsquery with stemming and word gaps' do
    assert_equal "'mcp <-> work'::tsquery", Search::Query.new('How MCP works').tsquery_sql
    assert_equal "'quasar'::tsquery", Search::Query.new('quasar').tsquery_sql
    # The stop word is skipped but its position is counted: one word between.
    assert_equal "'deploy <2> server'::tsquery", Search::Query.new('deploy the server').tsquery_sql
  end
end
