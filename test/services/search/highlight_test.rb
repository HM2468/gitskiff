require 'test_helper'

class Search::HighlightTest < ActiveSupport::TestCase
  test 'escapes HTML before adding mark elements' do
    result = Search::Highlight.render("<script>alert(1)</script>\u0001word\u0002")
    assert_equal '&lt;script&gt;alert(1)&lt;/script&gt;<mark>word</mark>', result
    assert result.html_safe?
  end

  test 'substring snippets preserve literal text and escape hostile markup' do
    result = Search::Highlight.substring('<img src=x onerror=alert(1)>中文正文', '中文')
    assert_includes result, '<mark>中文</mark>'
    assert_includes result, '&lt;img'
    assert_not_includes result, '<img'
  end

  test 'phrase rendering keeps only marks that form the phrase' do
    headline = "How \u0001MCP\u0002 \u0001works\u0002\n\n\u0001MCP\u0002 is JSON-RPC 2.0"
    result = Search::Highlight.render_phrase(headline, %w[mcp work], [ 1 ], %w[how])
    assert_includes result, '<mark>How MCP works</mark>', 'one span, stop word absorbed'
    assert_includes result, 'MCP is JSON-RPC', 'lone lexeme occurrence stays unmarked'
  end

  test 'phrase rendering honors word gaps and keeps single-word marks' do
    # gap 2 = one word between: 'deploy the server' and 'deploy a server'
    # both match, but 'deploy and big servers' (two words between) does not.
    gapped = "\u0001deploy\u0002 the \u0001server\u0002 but not \u0001deploy\u0002 and big \u0001servers\u0002"
    result = Search::Highlight.render_phrase(gapped, %w[deploy server], [ 2 ])
    assert_includes result, '<mark>deploy the server</mark>'
    assert_not_includes result, '<mark>deploy</mark> and'

    trailing = "\u0001payment\u0002 \u0001reconciliation\u0002 of the invoice"
    absorbed = Search::Highlight.render_phrase(trailing, %w[payment reconcili], [ 1 ], [], %w[of])
    assert_includes absorbed, '<mark>payment reconciliation of</mark> the invoice'

    single = "run \u0001runs\u0002 and \u0001running\u0002"
    assert_includes Search::Highlight.render_phrase(single, %w[run], []), '<mark>runs</mark> and <mark>running</mark>'
  end
end
