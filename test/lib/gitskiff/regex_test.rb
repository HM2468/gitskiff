# frozen_string_literal: true

# Standalone: ruby -Itest test/lib/gitskiff/regex_test.rb (no application boot).
# Gitskiff::Regex only holds patterns several places must agree on; these
# checks keep the Ruby and JavaScript copies of a shared pattern identical.
# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require_relative '../../../lib/gitskiff/regex'
require_relative '../../../lib/gitskiff/pull_request_extractor'

class RegexTest < Minitest::Test
  ROOT = File.expand_path('../../..', __dir__)

  def test_flash_quoted_object_matches_the_javascript_source
    js = File.read(File.join(ROOT, 'app/javascript/flash.js'))
    source = js[%r{const quoted =\s*/(.+)/gu$}, 1]
    refute_nil source, 'flash.js no longer defines the quoted-object pattern'
    assert_equal Gitskiff::Regex::FLASH_QUOTED_OBJECT.source, source
  end

  def test_flash_quoted_object_splits_out_the_quoted_names
    parts = 'Deleted 「Alpha」 and "beta"'.split(Gitskiff::Regex::FLASH_QUOTED_OBJECT)
    assert_equal [ 'Deleted ', 'Alpha', ' and ', 'beta' ], parts
    assert_equal [ "don't stop" ], "don't stop".split(Gitskiff::Regex::FLASH_QUOTED_OBJECT),
                 'an apostrophe inside a word is not a quote'
  end

  def test_git_object_ids
    sha1 = 'a' * 40
    assert_match Gitskiff::Regex::SHA1_OID, sha1
    refute_match Gitskiff::Regex::SHA1_OID, 'a' * 64
    assert_match Gitskiff::Regex::GIT_OID, sha1
    assert_match Gitskiff::Regex::GIT_OID, 'b' * 64
    refute_match Gitskiff::Regex::GIT_OID, 'A' * 40
  end

  def test_hex_rgb_color_and_cjk_script
    assert_match Gitskiff::Regex::LABEL_COLOR, 'DB2828'
    %w[#DB2828 DB2828zz #abc DB28].each { |value| refute_match Gitskiff::Regex::LABEL_COLOR, value }
    assert_match Gitskiff::Regex::HEX_RGB_COLOR, '#8C92A4'
    refute_match Gitskiff::Regex::HEX_RGB_COLOR, '8C92A4'
    assert_match Gitskiff::Regex::CJK_SCRIPT_CHARACTER, '部署 docker'
    refute_match Gitskiff::Regex::CJK_SCRIPT_CHARACTER, 'deploy docker'
  end

  def test_ticket_ident_patterns
    key = Gitskiff::Regex::TICKET_IDENT_KEY_PATTERN
    %w[ISSUE AB A1].each { |value| assert_match key, value }
    %w[I ABCDEF 1AB issue].each { |value| refute_match key, value }

    assert_equal %w[ISSUE 12], 'ISSUE-12'.match(Gitskiff::Regex::TICKET_IDENT_PATTERN).captures
    assert_equal 'ISSUE-12', 'see #ISSUE-12 and BUG-3'[Gitskiff::Regex::TICKET_IDENT]

    # A reference in prose is the bare ident, whole: no "#" (an entity), not
    # glued to a word, a path or a dash on either side
    reference = Gitskiff::Regex::TICKET_IDENT_REFERENCE
    assert_equal %w[ISSUE-12 BUG-3 ISSUE-4], 'see ISSUE-12, (BUG-3) and ISSUE-4.'.scan(reference)
    assert_empty 'fix-ISSUE-12 ISSUE-12abc tickets/ISSUE-12 #ISSUE-12 xISSUE-12'.scan(reference)

    # The search box looks one ticket up by a full ident (any case, "#"
    # optional); a number alone or anything else is a text search
    query = Gitskiff::Regex::TICKET_IDENT_QUERY
    %w[ISSUE-12 #ISSUE-12 issue-12 Ab-1].each { |value| assert_match query, value }
    %w[#123 12 ISSUE ISSUE- A-1 ABCDEFG-1 1A-2 ISSUE-12x ##ISSUE-12 中文].each { |value| refute_match query, value }

    # fuzzy_search matches the upper-cased text: a key — a prefix of a longer
    # one too — with an optional number prefix (empty after a trailing dash)
    prefix = Gitskiff::Regex::TICKET_IDENT_PREFIX
    assert_equal %w[ISSUE 1], 'ISSUE-1'.match(prefix).captures
    assert_equal [ 'ISS', nil ], 'ISS'.match(prefix).captures
    assert_equal [ 'ISSUE', '' ], 'ISSUE-'.match(prefix).captures
    assert_nil 'ISSUES'.match(prefix), 'longer than any key'
  end

  def test_ticket_priority_filter
    # The team ticket lists' priority filter is "<priority set id>:<level>", whole
    filter = Gitskiff::Regex::TICKET_PRIORITY_FILTER
    assert_equal %w[3 2], '3:2'.match(filter).captures
    %w[3 3: 3:x :2 3:2:1 a:2].each { |value| refute_match filter, value }
    refute_match filter, '3:2 '
    refute_match filter, "3:2\n"
  end

  def test_commit_message_ticket_references
    message = 'close ISSUE-1, https://example.com/team/repo/tickets/BUG-3 and fix-ISSUE-9'
    assert_equal %w[ISSUE-1 BUG-3], message.scan(Gitskiff::Regex::COMMIT_TICKET_REFERENCE).flatten
    assert_match Gitskiff::Regex::COMMIT_LINK_TICKETS, 'related ISSUE-7'
    refute_match Gitskiff::Regex::COMMIT_LINK_TICKETS, 'close ISSUE-7'
    prefix = Gitskiff::Regex::COMMIT_TICKET_PREFIX
    assert_equal 'ISSUE-12', '[ISSUE-12] Fix the login redirect'[prefix, 'ident']
    [ 'Fix [ISSUE-12]', ' [ISSUE-12] Fix', '[issue-12] Fix', 'ISSUE-12 Fix', '[ISSUE-12 ] Fix' ].each do |message|
      assert_nil message[prefix, 'ident'], message
    end
    assert_equal [ [ 're !3 and !4, ' ], [ 'comment !5' ] ], 're !3 and !4, comment !5'.scan(Gitskiff::Regex::COMMIT_PULL_REQUEST_COMMENT)
    assert_equal({ re: [ 3, 4 ], comment: [ 5 ] },
                 Gitskiff::PullRequestExtractor.comment_pull_request_by_message('re !3 and !4, comment !5'),
                 'every listed pull request is taken')

    close = /\A(?:#{Gitskiff::Regex::COMMIT_CLOSE_COMMAND})\z/
    %w[close closes closed closing Fix fixes fixed fixing resolve resolves resolved resolving].each { |word| assert_match close, word }
    refute_match close, 'fixer'
    gap = /\Aclose#{Gitskiff::Regex::COMMIT_COMMAND_GAP}ISSUE-1\z/
    assert_match gap, "close \n ISSUE-1"
    refute_match gap, 'close SS ISSUE-1', 'only whitespace separates a command from its tickets'
  end

  def test_cicd_names_and_local_paths
    assert_match Gitskiff::Regex::CICD_NAME, 'ci.lint_2'
    refute_match Gitskiff::Regex::CICD_NAME, '-ci'
    assert_match Gitskiff::Regex::CICD_CHECK_NAME, 'ci/lint'
    refute_match Gitskiff::Regex::CICD_CHECK_NAME, 'ci'
    assert_match Gitskiff::Regex::LOCAL_PATH, '/invoke?token=x'
    refute_match Gitskiff::Regex::LOCAL_PATH, '//evil.example.com/x'
    assert_match Gitskiff::Regex::HOSTNAME, 'jenkins.internal'
    refute_match Gitskiff::Regex::HOSTNAME, 'bad_host'
  end
end
