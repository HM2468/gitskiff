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
end
