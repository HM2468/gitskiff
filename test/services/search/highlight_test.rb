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

  test 'marked words must stem to their lexeme, not merely start with it' do
    # ts_headline never marks these itself, but the rule is what keeps the
    # doc-body highlighter honest — 'Gitaly' / 'HookService' / 'GitLab'
    # pass a bare prefix check against 'git' / 'hook' although PG never
    # lexizes them that way.
    assert_not Search::Highlight.word_matches?('Gitaly', 'git')
    assert_not Search::Highlight.word_matches?("Gitaly's", 'git')
    assert_not Search::Highlight.word_matches?('HookService', 'hook')
    assert_not Search::Highlight.word_matches?('GitLab', 'git')
    assert_not Search::Highlight.word_matches?('hooker', 'hook')

    assert Search::Highlight.word_matches?('hooks', 'hook')
    assert Search::Highlight.word_matches?('hooking', 'hook')
    assert Search::Highlight.word_matches?('(Hooks,', 'hook')
    assert Search::Highlight.word_matches?('running', 'run'), 'consonant doubling'
    assert Search::Highlight.word_matches?('stopped', 'stop'), 'consonant doubling'
    assert Search::Highlight.word_matches?('created', 'creat')
    assert Search::Highlight.word_matches?('create', 'creat')
    assert Search::Highlight.word_matches?('sizing', 'size'), 'dropped e is not restored'
    assert Search::Highlight.word_matches?('quickly', 'quick')
    assert Search::Highlight.word_matches?('policy', 'polici'), 'trailing y swaps for i'
    assert Search::Highlight.word_matches?('studying', 'studi'), 'suffix plus y swap'
    assert Search::Highlight.word_matches?("Gitaly's", 'gitali'), 'possessive strips before stemming'
  end

  test 'a lexicon overrides the remainder approximation for chain validation' do
    # 'Deployment' lexizes to 'deploy' but word_matches? cannot know
    # (statement, by contrast, stays whole); a lexicon answers exactly,
    # so render_phrase marks whatever it accepts.
    lexicon = Class.new do
      def matches?(word, lexeme)
        word.casecmp('deployment').zero? && lexeme == 'deploy'
      end
    end.new
    headline = "\u0001Deployment\u0002 readiness checklist"
    result = Search::Highlight.render_phrase(headline, %w[deploy], [], [], [], lexicon:)
    assert_includes result, '<mark>Deployment</mark>'
    refute Search::Highlight.render_phrase(headline, %w[statement], [], [], [], lexicon:).include?('<mark>')
  end

  test 'the PG lexicon resolves derivations the approximation misses' do
    lexicon = Search::Highlight::Lexicon.new(%w[Deployment statement runs git-hook])
    assert lexicon.matches?('Deployment', 'deploy'), 'deployment -> deploy'
    assert_not lexicon.matches?('statement', 'deploy'), 'statement stays whole'
    assert lexicon.matches?('runs', 'run')
    assert lexicon.matches?('git-hook', 'git'), 'compounds lexize to their parts too'
    assert_not lexicon.matches?('absent', 'run'), 'words outside the lexicon never match'
  end

  test 'hyphenated compounds count one word per part in the gap arithmetic' do
    # PG indexes 'git-based' as lexemes git+base, so 'git-based hook' has a
    # gap of 2 — it must not chain like the adjacent 'git hook'.
    compound = "the \u0001git\u0002-based \u0001hook\u0002 logic and the \u0001git\u0002-\u0001hook\u0002 config"
    result = Search::Highlight.render_phrase(compound, %w[git hook], [ 1 ])
    assert_not_includes result, '<mark>git-based', 'gap-2 compound does not chain'
    assert_includes result, '<mark>git-hook</mark> config', 'compound parts chain like PG'
  end
end
