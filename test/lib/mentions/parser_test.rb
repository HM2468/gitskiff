# frozen_string_literal: true

require 'test_helper'

class Mentions::ParserTest < ActiveSupport::TestCase
  def usernames(body) = Mentions::Parser.usernames(body)

  test 'returns lowercased usernames in first-occurrence order without duplicates' do
    assert_equal %w[alice bob], usernames('@Alice ping @bob and @alice again')
  end

  test 'strips trailing punctuation and keeps dots and hyphens inside a name' do
    assert_equal %w[gina-x first.last frank], usernames('Thanks @gina-x, @first.last! (@frank).')
  end

  test 'ignores code, links, quotes and addresses' do
    body = <<~MD
      inline `@coder`, mail someone@example.com, url https://host/@path
      [@linked](https://example.com)

      > @quoted said this

      ```
      @fenced
      ```
    MD

    assert_empty usernames(body)
  end

  test 'an escaped mention is neither parsed nor rendered as a link' do
    assert_equal %w[bob], usernames('\\@alice and @bob')
    refute_includes Markdown::Renderer.note('\\@alice', {}), 'gfm-user'
  end

  test 'ignores names that are not valid usernames' do
    assert_empty usernames('@- @@double')
  end

  test 'caps the number of usernames' do
    body = (1..25).map { |i| "@user#{i}" }.join(' ')

    assert_equal Mentions::Parser::MAX_USERNAMES, usernames(body).size
    assert_equal 'user1', usernames(body).first
  end

  test 'blank bodies have no mentions' do
    assert_empty usernames(nil)
    assert_empty usernames('')
  end
end
