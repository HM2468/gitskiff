# frozen_string_literal: true

require 'test_helper'

class PathRulesTest < ActiveSupport::TestCase
  Rules = Gitskiff::PathRules

  test 'reserved words are matched whole and in any case' do
    assert Rules.reserved_namespace_path?('Admin')
    assert_not Rules.reserved_namespace_path?('admins')
    assert Rules.reserved_repo_path?('Tickets')
    assert Rules.reserved_repo_path?('blob')
    assert_not Rules.reserved_repo_path?('gitskiff')
  end

  test 'forbidden repository suffixes' do
    assert_equal %w[.git], Rules.forbidden_repo_suffixes('app.GIT')
    assert_empty Rules.forbidden_repo_suffixes('app.github')
  end

  test 'git ref names' do
    %w[main feature/login v1.0].each { |name| assert GitObject::RefValidator.validate(name), name }
    [ '/main', 'main/', 'main.', 'a..b', 'a//b', 'a@{1}', 'a.lock', 'a b', 'a:b', 'HEAD', '-x', 'refs/heads/x' ].each do |name|
      assert_not GitObject::RefValidator.validate(name), name
    end
  end
end
