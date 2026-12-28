# frozen_string_literal: true

require 'minitest/autorun'

# An ERB comment ends at its first closing delimiter: a tag written inside one
# (a usage example, say) prints the rest of the comment on every page.
class ViewCommentTest < Minitest::Test
  def test_erb_comments_hold_no_tags
    root = File.expand_path('../..', __dir__)
    broken = Dir[File.join(root, 'app/views/**/*.erb')].select do |path|
      File.read(path).scan(/<%#(.*?)%>/m).any? { |(body)| body.include?('<%') }
    end
    assert_empty broken.map { |path| path.delete_prefix("#{root}/") }
  end
end
