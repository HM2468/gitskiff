require 'test_helper'

class Search::HighlightTest < ActiveSupport::TestCase
  test 'escapes HTML before adding mark elements' do
    result = Search::Highlight.render("<script>alert(1)</script>\u0001word\u0002")
    assert_equal '&lt;script&gt;alert(1)&lt;/script&gt;<mark>word</mark>', result
    assert result.html_safe?
  end

  test 'line keeps the fragment line with the most hits, as plain text' do
    headline = "intro \u0001deploy\u0002 note\n## **\u0001Deploy\u0002** the \u0001deployment\u0002\nafter"
    assert_equal '<mark>Deploy</mark> the <mark>deployment</mark>', Search::Highlight.line(headline)
    assert_nil Search::Highlight.line("no hits here\nat all"), 'title-only hits have no snippet'
  end

  test 'substring lines mark every occurrence and escape hostile markup' do
    body = "first line\n<img src=x onerror=alert(1)>中文正文 and 中文 again\n"
    result = Search::Highlight.substring_line(body, '中文')
    assert_equal 2, result.scan('<mark>中文</mark>').size
    assert_includes result, '&lt;img'
    assert_not_includes result, '<img'
    assert_nil Search::Highlight.substring_line(body, 'absent')
  end

  test 'matching words are the words PG stems to a query lexeme' do
    words = Search::Highlight.matching_words('Deployment of the deploy; a statement runs git-hook', %w[deploy run hook])
    assert_equal %w[deploy deployment hook runs], words.sort
  end
end
