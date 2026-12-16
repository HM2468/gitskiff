# frozen_string_literal: true

require 'test_helper'

# Lfsd::BackfillService against a client that answers like lfsd's admin
# endpoints and records what was called. The repositories are real rows in a
# transaction that is rolled back, so the name resolution goes through the
# production Repo.find_with_namespace and nothing reaches Gitaly.
class Lfsd::BackfillServiceTest < ActiveSupport::TestCase
  # Answers like lfsd and records every call; backfill moves the names of
  # the map onto their ids as lfsd does
  class FakeClient
    attr_reader :state, :calls

    def initialize(legacy_column:, unresolved: {}, repos: {})
      @state = {
        'legacy_column' => legacy_column,
        'legacy_links' => unresolved.values.sum,
        'unresolved' => unresolved.map { |name, links| { 'repo_name' => name, 'links' => links } },
        'repos' => repos.map { |id, links| { 'repo_id' => id, 'links' => links } }
      }
      @calls = []
    end

    def repo_links = @state.deep_dup

    def backfill(map)
      @calls << [ :backfill, map ]
      return { 'skipped' => true, 'reason' => 'no legacy column' } unless @state['legacy_column']

      moved = 0
      map.each do |name, rid|
        entry = @state['unresolved'].find { |e| e['repo_name'] == name } or next
        existing = @state['repos'].find { |e| e['repo_id'] == rid }
        existing ? existing['links'] += entry['links'] : @state['repos'] << { 'repo_id' => rid, 'links' => entry['links'] }
        moved += entry['links']
        @state['unresolved'].delete(entry)
      end
      @state['legacy_links'] = @state['unresolved'].sum { |entry| entry['links'] }
      { 'moved' => moved, 'duplicates' => 0, 'recounted' => moved, 'unresolved' => @state['unresolved'].deep_dup }
    end

    def unlink_repo(rid)
      @calls << [ :unlink_repo, rid ]
      entry = @state['repos'].find { |e| e['repo_id'] == rid }
      @state['repos'].delete(entry) if entry
      entry ? entry['links'] : 0
    end

    def finalize
      @calls << [ :finalize ]
      @state['legacy_column'] = false
      { 'dropped' => true }
    end
  end

  # Yields a user and a personal repository of theirs, inside a transaction
  # that is rolled back
  def with_repositories
    ActiveRecord::Base.transaction do
      user = User.create!(
        username: "test_lfsd_#{SecureRandom.hex(4)}", email: "#{SecureRandom.hex(4)}@example.com",
        password: 'password123', password_confirmation: 'password123', name: 'Lfsd Test User'
      )
      repo = Repo.create!(name: 'lfs-demo', path: 'lfs-demo', namespace: user.namespace, team_id: 0, creator: user)
      yield user, repo
      raise ActiveRecord::Rollback
    end
  end

  # [ summary, output ]
  def run_service(client, **options)
    output = StringIO.new
    [ Lfsd::BackfillService.new(client:, output:, **options).call, output.string ]
  end

  # An id no repository has
  def missing_id = Repo.maximum(:id).to_i + 1000

  test 'moves the links of every name that resolves to a repository and reports the rest with the map command' do
    with_repositories do |_user, repo|
      full_path = repo.path_with_namespace
      client = FakeClient.new(legacy_column: true, unresolved: { full_path => 5, 'old-team/no-such-repo' => 2 })
      summary, output = run_service(client)

      assert_equal [ [ :backfill, { full_path => repo.id } ] ], client.calls
      assert_equal [ 5, 0, 5 ], summary.values_at(:moved, :duplicates, :recounted)
      assert_equal [ 'old-team/no-such-repo' ], summary[:unresolved]
      assert_includes output, '==> lfsd legacy links: 7 row(s) under 2 name(s)'
      assert_includes output, "==> #{full_path} (5 links): repository ##{repo.id} (#{full_path})"
      assert_includes output, '==> moved 5, duplicates 0, recounted 5'
      assert_includes output, '==> old-team/no-such-repo (2 links): no repository by this name or its path history'
      assert_includes output, '==> 1 name(s) unresolved — map it by hand:'
      assert_includes output, 'LFS_BACKFILL_MAP=old-team/no-such-repo=<repo id> bin/rails lfsd:backfill'
    end
  end

  test 'a name under an old namespace lists the repositories with that path as candidates' do
    with_repositories do |_user, repo|
      client = FakeClient.new(legacy_column: true, unresolved: { "old-team/#{repo.path}" => 5 })
      _summary, output = run_service(client)

      assert_includes output, "old-team/#{repo.path} (5 links): no repository by this name or its path history"
      assert_includes output, " — repositories with this path: ##{repo.id} #{repo.path_with_namespace}"
    end
  end

  test 'a name that resolves to nothing takes the manual map, whatever its case' do
    with_repositories do |_user, repo|
      client = FakeClient.new(legacy_column: true, unresolved: { 'old-team/lfs-demo' => 5 })
      summary, output = run_service(client, manual_map: { 'Old-Team/LFS-Demo' => repo.id })

      assert_equal [ [ :backfill, { 'old-team/lfs-demo' => repo.id } ] ], client.calls
      assert_equal 5, summary[:moved]
      assert_empty summary[:unresolved]
      assert_includes output, "==> old-team/lfs-demo (5 links): repository ##{repo.id} (#{repo.path_with_namespace})"
    end
  end

  test 'a database without the legacy column has nothing to migrate and is not finalized' do
    with_repositories do |_user, repo|
      client = FakeClient.new(legacy_column: false, repos: { repo.id => 2 })
      summary, output = run_service(client, finalize: true)

      assert_empty client.calls
      assert_equal [], summary[:orphans]
      assert_includes output, '==> nothing to migrate: lfsd has no legacy column'
      refute_includes output, 'finalized'
    end
  end

  test 'a dry run prints the plan, orphans included, and changes nothing' do
    with_repositories do |_user, repo|
      client = FakeClient.new(legacy_column: true, unresolved: { repo.path_with_namespace => 5 }, repos: { missing_id => 1 })
      summary, output = run_service(client, dry_run: true, prune: true, finalize: true)

      assert_empty client.calls
      assert_equal [], summary[:unresolved]
      assert_includes output, "==> #{repo.path_with_namespace} (5 links): repository ##{repo.id} (#{repo.path_with_namespace})"
      assert_includes output, "==> WARNING: repository ##{missing_id} (1 links) no longer exists here — rerun with PRUNE=1"
      refute_includes output, 'moved'
      refute_includes output, 'dropped'
    end
  end

  test 'repository ids that no longer exist are reported, and unlinked with prune' do
    client = FakeClient.new(legacy_column: false, repos: { missing_id => 3 })
    summary, output = run_service(client)

    assert_empty client.calls
    assert_equal [ missing_id ], summary[:orphans]
    assert_includes output, "==> WARNING: repository ##{missing_id} (3 links) no longer exists here — rerun with PRUNE=1 to remove its links"

    client = FakeClient.new(legacy_column: false, repos: { missing_id => 3 })
    summary, output = run_service(client, prune: true)

    assert_equal [ [ :unlink_repo, missing_id ] ], client.calls
    assert_equal 1, summary[:pruned]
    assert_equal [ missing_id ], summary[:orphans]
    assert_includes output, "==> unlinked repository ##{missing_id}: 3 link(s)"
  end

  test 'finalize drops the legacy column only once no name is unresolved' do
    client = FakeClient.new(legacy_column: true, unresolved: { 'old-team/lfs-demo' => 1 })
    summary, output = run_service(client, finalize: true)

    assert_empty client.calls
    refute summary[:finalized]
    assert_includes output, '==> not finalized: 1 name(s) unresolved'

    with_repositories do |_user, repo|
      client = FakeClient.new(legacy_column: true, unresolved: { 'old-team/lfs-demo' => 1 })
      summary, output = run_service(client, manual_map: { 'old-team/lfs-demo' => repo.id }, finalize: true)

      assert_equal [ [ :backfill, { 'old-team/lfs-demo' => repo.id } ], [ :finalize ] ], client.calls
      assert summary[:finalized]
      assert_includes output, '==> legacy column dropped'
    end
  end

  test 'parse_map reads owner/repo=id entries and refuses anything else' do
    assert_equal({ 'a/b' => 12, 'c/d' => 3 }, Lfsd::BackfillService.parse_map('a/b=12, C/D=3,'))
    assert_equal({}, Lfsd::BackfillService.parse_map(nil))

    [ 'a/b', 'a/b=x', 'a/b=0=1', '=12' ].each do |entry|
      error = assert_raises(ArgumentError) { Lfsd::BackfillService.parse_map(entry) }
      assert_includes error.message, entry
    end
  end
end
