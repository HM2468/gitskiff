# frozen_string_literal: true

# Standalone checks of the branch pairing, the authorship, the reviewers and
# the data behind demo:create_pull_requests; no application boot, no database
# or Gitaly writes.
return if defined?(Rails.application) && Rails.application

# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require_relative '../../../app/lib/seeder/demo_pull_requests'

class DemoPullRequestsTest < Minitest::Test
  User   = Struct.new(:id, :username)
  Commit = Struct.new(:short_id, :title)
  Label  = Struct.new(:id, :name)
  # The default labels a repository starts with (Label::DEFAULT_LABELS)
  LABEL_NAMES = %w[bug enhancement feature duplicate invalid question wontfix].freeze

  def setup
    @users = Seeder::DemoPullRequests::DEFAULT_AUTHORS.each_with_index.to_h { |name, index| [ name, User.new(index + 1, name) ] }
    # demo-dave, a Member, cannot submit a review, so the task never asks him
    @reviewers = @users.values.reject { |user| user.username == 'demo-dave' }
    @labels    = LABEL_NAMES.each_with_index.map { |name, index| Label.new(index + 8, name) }
    @seeder    = Seeder::DemoPullRequests.new(nil, @users.values, reviewers: @reviewers, labels: @labels)
  end

  # The twenty pairs without their targets: numbering, source and author are
  # what the reviewer deal and the second label read
  def pending_pairs
    (1..20).map do |number|
      Seeder::DemoPullRequests::Pair.new(number:, source: format('source-%02d-abcdef0', number), user: @seeder.author_for(number))
    end
  end

  # { username => how many of the author's pull requests they review }
  def review_counts(pairs)
    pairs.flat_map(&:reviewers).map(&:username).tally
  end

  def test_branches_pair_by_number_and_other_names_are_ignored
    sources, targets = Seeder::DemoPullRequests.pair_branches(
      %w[main target-02-fdf5e92 source-01-2d51f28 feature-x source-02-416651b target-01-fdf5e92 target-10-fdf5e92]
    )
    assert_equal({ 1 => 'source-01-2d51f28', 2 => 'source-02-416651b' }, sources)
    assert_equal({ 1 => 'target-01-fdf5e92', 2 => 'target-02-fdf5e92', 10 => 'target-10-fdf5e92' }, targets)
  end

  def test_two_branches_of_a_kind_under_one_number_are_refused
    error = assert_raises(ArgumentError) { Seeder::DemoPullRequests.pair_branches(%w[source-01-2d51f28 source-01-fdf5e92]) }
    assert_equal 'two source branches for pair 01: source-01-2d51f28 and source-01-fdf5e92', error.message
  end

  def test_four_pairs_per_author_in_the_authors_order
    authors = (1..20).map { |number| @seeder.author_for(number).username }
    assert_equal Seeder::DemoPullRequests::DEFAULT_AUTHORS.flat_map { |name| [ name ] * Seeder::DemoPullRequests::PER_AUTHOR }, authors
    assert_equal 'demo-dave', @seeder.author_for(21).username
  end

  def test_every_pair_has_a_unique_title_a_known_label_and_a_summary
    pulls = Seeder::DemoPullRequests::PULLS
    assert_equal (1..20).to_a, pulls.keys.sort
    assert_equal pulls.size, pulls.values.map { |pull| pull[:title] }.uniq.size
    pulls.each do |number, pull|
      assert_includes Seeder::DemoPullRequests::LABELS, pull[:label], "pair #{number}"
      assert_match(/\A[A-Z].+\.\z/, pull[:summary], "pair #{number}")
    end
  end

  def test_body_lists_the_newest_commits_and_counts_the_rest
    commits = (1..10).map { |index| Commit.new("sha#{index}", "Commit #{index}") }
    listed  = commits.first(Seeder::DemoPullRequests::LISTED_COMMITS).map { |commit| "- `#{commit.short_id}` #{commit.title}" }

    body = Seeder::DemoPullRequests.body('Summary.', commits, 63)
    assert_equal [ 'Summary.', '', '## Commits', '', *listed, '', '_55 more commits — see the Commits tab._' ].join("\n"), body

    one_more = Seeder::DemoPullRequests.body('Summary.', commits, listed.size + 1)
    assert_match(/_1 more commit — see the Commits tab\._\z/, one_more)

    complete = Seeder::DemoPullRequests.body('Summary.', commits.first(2), 2)
    assert_equal "Summary.\n\n## Commits\n\n- `sha1` Commit 1\n- `sha2` Commit 2", complete
  end

  def test_every_pull_request_gets_two_reviewers_who_may_review_and_never_its_author
    @seeder.assign_reviewers(pending_pairs).each do |pair|
      assert_equal Seeder::DemoPullRequests::REVIEWERS_PER_PULL, pair.reviewers.uniq.size, "pair #{pair.number}"
      refute_includes pair.reviewers, pair.user, "pair #{pair.number}"
      pair.reviewers.each { |reviewer| assert_includes @reviewers, reviewer, "pair #{pair.number}" }
    end
  end

  def test_reviewers_are_dealt_evenly_over_an_authors_pull_requests
    by_author = @seeder.assign_reviewers(pending_pairs).group_by(&:user)

    # Dave's four: the four others may review, two pull requests each
    dave = @users['demo-dave']
    assert_equal({ 'demo-alice' => 2, 'demo-bob' => 2, 'demo-carol' => 2, 'demo-eve' => 2 }, review_counts(by_author[dave]))

    # Everyone else's four: three colleagues may review, two or three pull requests each
    (@users.values - [ dave ]).each do |author|
      counts = review_counts(by_author[author])
      assert_equal 3, counts.size, author.username
      assert counts.values.all? { |count| (2..3).cover?(count) }, "#{author.username}: #{counts}"
    end
  end

  def test_the_reviewers_vary_between_pull_requests_and_stay_the_same_on_every_run
    pairs     = @seeder.assign_reviewers(pending_pairs)
    reviewers = pairs.to_h { |pair| [ pair.number, pair.reviewers.map(&:username) ] }
    assert_operator reviewers.values.uniq.size, :>, 5, 'the deal is random, not one fixed pair'

    again = Seeder::DemoPullRequests.new(nil, @users.values, reviewers: @reviewers).assign_reviewers(pending_pairs)
    assert_equal reviewers, again.to_h { |pair| [ pair.number, pair.reviewers.map(&:username) ] }
  end

  def test_a_joined_pair_asks_for_no_reviewers
    pairs        = pending_pairs
    pairs[0].existing = Object.new
    assigned     = @seeder.assign_reviewers(pairs)
    assert_empty assigned[0].reviewers
    assert_equal 2, assigned[1].reviewers.size
  end

  def test_a_pull_request_gets_the_colleagues_there_are_when_fewer_may_review
    alice      = @users['demo-alice']
    only_alice = Seeder::DemoPullRequests.new(nil, @users.values, reviewers: [ alice ])
    only_alice.assign_reviewers(pending_pairs).each do |pair|
      assert_equal(pair.user == alice ? [] : [ alice ], pair.reviewers, "pair #{pair.number}")
    end
  end

  def test_the_second_label_is_never_the_pull_requests_own_and_stays_the_same
    extras = pending_pairs.map do |pair|
      own   = Seeder::DemoPullRequests::PULLS.dig(pair.number, :label)
      extra = @seeder.extra_label_for(pair, own)
      refute_equal own, extra.name, "pair #{pair.number}"
      assert_includes @labels.map(&:name), extra.name, "pair #{pair.number}"
      assert_equal extra.name, @seeder.extra_label_for(pair, own).name, "pair #{pair.number} is drawn the same again"
      extra.name
    end
    assert_operator extras.uniq.size, :>, 1, 'the draw is random, not one fixed label'
  end

  def test_there_is_no_second_label_without_another_label
    one  = Seeder::DemoPullRequests.new(nil, @users.values, labels: [ Label.new(8, 'bug') ])
    pair = pending_pairs.first
    assert_nil one.extra_label_for(pair, 'bug')
    assert_equal 'bug', one.extra_label_for(pair, nil).name
  end
end
