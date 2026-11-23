require 'test_helper'

class Search::HighlightTest < ActiveSupport::TestCase
  test 'escapes HTML before adding mark elements' do
    result = Search::Highlight.render("<script>alert(1)</script>\u0001word\u0002")
    assert_equal '&lt;script&gt;alert(1)&lt;/script&gt;<mark>word</mark>', result
    assert result.html_safe?
  end

  test 'line keeps the fragment line with the most phrase hits, as plain text' do
    headline = "intro \u0001deploy\u0002 note\n## **\u0001Deploy\u0002** the \u0001deployment\u0002\nafter"
    phrase = Search::Query.new('deploy').phrase(Search::Highlight.words(headline))
    assert_equal '<mark>Deploy</mark> the <mark>deployment</mark>', Search::Highlight.line(headline, phrase)
    assert_nil Search::Highlight.line("no hits here\nat all", phrase), 'title-only hits have no snippet'
  end

  test 'substring lines mark every occurrence and escape hostile markup' do
    body = "first line\n<img src=x onerror=alert(1)>中文正文 and 中文 again\n"
    result = Search::Highlight.substring_line(body, '中文')
    assert_equal 2, result.scan('<mark>中文</mark>').size
    assert_includes result, '&lt;img'
    assert_not_includes result, '<img'
    assert_nil Search::Highlight.substring_line(body, 'absent')
  end

  test 'phrases mark as one whole span, keeping the query joiners' do
    text = 'the git hook and git-hooks plus git-hook, also gitaly hooks and git-hookery'
    phrase = Search::Query.new('git-hook').phrase(Search::Highlight.words(text))
    assert_equal({ terms: [ %w[git], %w[hook hooks] ], joiners: %w[hyphen] }, phrase.client_values)
    assert_equal 'the git hook and <mark>git-hooks</mark> plus <mark>git-hook</mark>, also gitaly hooks and git-hookery',
                 phrase.mark(text)
  end

  test 'stop words in a phrase match their literal form' do
    text = 'How MCP works. The MCP server is unrelated.'
    phrase = Search::Query.new('How MCP works').phrase(Search::Highlight.words(text))
    assert_equal '<mark>How MCP works</mark>. The MCP server is unrelated.', phrase.mark(text)
  end
end
