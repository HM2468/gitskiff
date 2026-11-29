# frozen_string_literal: true

# Standalone: ruby -Itest test/unit/regex_test.rb (no application boot).
# Gitskiff::Regex only holds patterns several places must agree on; these
# checks keep the Ruby and JavaScript copies of a shared pattern identical.
require 'minitest/autorun'
require_relative '../../lib/gitskiff/regex'

class RegexTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)

  def test_flash_quoted_object_matches_the_javascript_source
    js = File.read(File.join(ROOT, 'app/javascript/flash.js'))
    source = js[%r{const quoted = /(.+)/gu$}, 1]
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
    assert_match Gitskiff::Regex::HEX_RGB_COLOR, '#8C92A4'
    refute_match Gitskiff::Regex::HEX_RGB_COLOR, '8C92A4'
    assert_match Gitskiff::Regex::CJK_SCRIPT_CHARACTER, '部署 docker'
    refute_match Gitskiff::Regex::CJK_SCRIPT_CHARACTER, 'deploy docker'
  end
end
