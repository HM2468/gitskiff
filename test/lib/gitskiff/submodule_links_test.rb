# frozen_string_literal: true

require 'test_helper'

# Submodule links: well-known public forges get standard web / tree links,
# this instance's own host gets links on its configured scheme, any other
# host just its URL.
class Gitskiff::SubmoduleLinksTest < ActiveSupport::TestCase
  Submodule = Struct.new(:id, :path)
  SHA = 'a' * 40
  COMMIT = 'b' * 40

  def links_for(url)
    repository = Object.new
    repository.define_singleton_method(:submodule_urls_for) { |_sha| { 'sub' => url } }
    Gitskiff::SubmoduleLinks.new(repository).for(Submodule.new(COMMIT, 'sub'), SHA)
  end

  test 'github.com and gitlab.com get standard links' do
    %w[github.com gitlab.com].each do |host|
      links = links_for("git@#{host}:owner/lib.git")

      assert_equal "https://#{host}/owner/lib", links.web
      assert_equal "https://#{host}/owner/lib/tree/#{COMMIT}", links.tree
    end
  end

  test 'the instance host gets self links' do
    host = Settings.gitskiff.host
    links = links_for("https://#{host}/team/lib.git")

    assert_equal "#{Settings.gitskiff.https ? 'https' : 'http'}://#{host}/team/lib", links.web
    assert_equal "#{links.web}/tree/#{COMMIT}", links.tree
  end

  test 'any other host only links its URL' do
    links = links_for('https://git.example.com/team/lib.git')

    assert_equal 'https://git.example.com/team/lib', links.web
    assert_nil links.tree
  end
end
