# frozen_string_literal: true

require 'test_helper'

class ActivitiesTest < ActiveSupport::TestCase
  self.use_transactional_tests = true

  # The calendar's "now"; activities recorded through the factory are stamped
  # with the current time, so the clock stops here too.
  NOW = Time.utc(2026, 11, 14, 12)

  setup do
    travel_to NOW
    setup_release_test_context
    @viewer = User.create!(username: "viewer-#{SecureRandom.hex(4)}", email: "viewer-#{SecureRandom.hex(4)}@example.com",
      password: 'password123', name: 'Viewer')
  end

  teardown do
    Repo.set_callback(:commit, :after, :on_repo_commit)
  end

  test 'calendar counts facts once on the actor and platform date' do
    record(Event::CREATED, target: @repo, at: Time.utc(2026, 11, 13, 17))
    record(Event::PUSHED, at: Time.utc(2026, 11, 13, 18))
    record(Event::JOINED, target: @repo)
    record(Event::UPDATED, target: @repo)
    record(Event::CREATED, target: @repo, origin: 'system')
    result = calendar.call
    assert_equal 2, result[:total]
    assert_equal({ '2026-11-14' => 2 }, result[:contributions])
    assert_equal 2, calendar.on_day('2026-11-14').count
    assert_equal [ 2026 ], calendar.years
  end

  test 'current range is rolling twelve months, historical range is the whole leap year' do
    current = calendar
    assert_equal Date.new(2025, 11, 15), current.from
    assert_equal Date.new(2026, 11, 14), current.to
    past = calendar(year: 2024)
    assert_equal Date.new(2024, 1, 1), past.from
    assert_equal Date.new(2024, 12, 31), past.to
    record(Event::CREATED, target: @repo, at: Time.utc(2024, 2, 29, 12))
    assert_equal 1, past.call[:contributions]['2024-02-29']
  end

  test 'DST and timezone boundaries use the same scope for counts and details' do
    [ Time.utc(2026, 3, 8, 7), Time.utc(2026, 3, 9, 3, 59), Time.utc(2026, 3, 9, 4) ].each do |time|
      record(Event::CREATED, target: @repo, at: time)
    end
    ny = calendar(timezone: 'America/New_York')
    assert_equal 2, ny.call[:contributions]['2026-03-08']
    assert_equal 2, ny.on_day('2026-03-08').count
    assert_equal 1, ny.on_day('2026-03-09').count
    assert_raises(ArgumentError) { calendar(timezone: "UTC'; DROP TABLE events; --") }
    assert_raises(ArgumentError) { calendar(timezone: 'Beijing') }
    assert_raises(Date::Error) { ny.on_day('2026-02-30') }
  end

  test 'repo visibility changes and missing targets hide counts and years immediately' do
    record(Event::CREATED, target: @repo, at: Time.utc(2024, 6, 1))
    assert_equal [ 2026, 2024 ], calendar.years
    @repo.update_column(:visibility, 'private')
    assert_empty calendar(year: 2024).call[:contributions]
    assert_equal [ 2026 ], calendar.years
    assert_equal 1, calendar(viewer: @user, year: 2024).call[:total]
    @repo.delete
    assert_empty calendar(viewer: @user, year: 2024).call[:contributions]
  end

  test 'team membership alone does not open restricted repos and revoked grants disappear' do
    team = build_team
    @repo.update_columns(team_id: team.id, visibility: 'private')
    record(Event::CREATED, target: @repo)
    role = TeamRole.create!(team:, name: 'No content', permissions_1: 0, permissions_2: 0)
    member = TeamMember.create!(team:, user: @viewer, team_role: role)
    assert_equal 0, calendar(viewer: @viewer).call[:total]
    grant = RepoMember.create!(repo: @repo, user: @viewer, access_level: 'reader')
    assert_equal 1, calendar(viewer: @viewer).call[:total]
    member.update_column(:active, false)
    assert_equal 0, calendar(viewer: @viewer).call[:total]
    member.update_column(:active, true)
    grant.delete
    assert_equal 0, calendar(viewer: @viewer).call[:total]
  end

  # A team role's repository level opens the team's private repositories,
  # their pull requests and the tickets bound to them in the feed (Repo Viewer
  # and above); the team's tickets without a repository follow the ticket read
  # bit alone, whatever the level
  test 'the feed follows the team role repository level, unbound tickets their own bit' do
    team = build_team
    @repo.update_columns(team_id: team.id, visibility: 'private')
    record(Event::CREATED, target: @repo)
    pull_id = PullRequest.insert_all!([ { repo_id: @repo.id, team_id: team.id, author_id: @user.id, iid: 1,
      title: 'feed pull request', source_branch: 'feature', target_branch: 'main',
      created_at: NOW, updated_at: NOW } ]).rows.first.first
    record(Event::CREATED, target: PullRequest.find(pull_id))
    record(Event::CREATED, target: raw_ticket(team:))
    record(Event::CREATED, target: raw_ticket(team:, repo_id: @repo.id))
    no_bits = { permissions_1: 0, permissions_2: 0 }

    # The feed of a user's actions shows an event only when the author may
    # see its target too (VisibleScope#resolve), so the author — no member
    # of the raw-inserted team — reads the team's unbound tickets
    TeamMember.create!(team:, user: @user, team_role: TeamRole.create!(team:, name: 'Feed author', permissions_1: 1, permissions_2: 0))

    developer = TeamRole.create!(team:, name: 'Feed developer', **no_bits, repo_access_level: RepoMember::DEVELOPER)
    membership = TeamMember.create!(team:, user: @viewer, team_role: developer)
    assert_equal 3, calendar(viewer: @viewer).call[:total],
                 'the repository, its pull request and the ticket bound to it, not the unbound one'

    membership.update_column(:role_id, TeamRole.create!(team:, name: 'Feed contractor', permissions_1: 1, permissions_2: 0).id)
    assert_equal 1, calendar(viewer: @viewer).call[:total], 'the ticket read bit alone opens the unbound ticket, no repository'

    membership.update_column(:role_id, TeamRole.create!(team:, name: 'Feed nothing', **no_bits).id)
    assert_equal 0, calendar(viewer: @viewer).call[:total]
  end

  test 'quiet team ticket creation records one activity, with the original creator and no notification' do
    team = build_team
    role = TeamRole.create!(team:, name: 'Ticket reader', permissions_1: 1, permissions_2: 0)
    TeamMember.create!(team:, user: @user, team_role: role)
    ticket = raw_ticket(team:)
    ticket.skip_notify = true
    first = Events::Factory.create_activity(ticket, Event::CREATED)
    assert first.persisted?
    assert_equal @user.id, first.author_id
    assert_equal 'seed', first.origin
    # Scoped to this ticket: other lanes record events and notifications meanwhile
    refute NotifyEvent.where(subject_type: 'Ticket', subject_id: ticket.id.to_s).exists?
    assert_no_difference -> { Event.where(target: ticket).count } do
      Events::Factory.create_activity(ticket, Event::CREATED)
    end
    assert_equal 1, calendar(viewer: @user).call[:total]
    assert_equal 0, calendar.call[:total]
  end

  test 'an asynchronous event is handed to the record job' do
    handed = capture_enqueues(Events::RecordJob)
    ref = Struct.new(:name, :commit).new('topic', Struct.new(:id).new('b' * 40))
    Event.create_ref_event(@repo, @user, ref)
    assert_equal 1, handed.size
  ensure
    restore_singleton_method(Events::RecordJob, :perform_later)
  end

  test 'repeated legitimate state changes are separate facts and system commands are excluded' do
    ticket = raw_ticket
    2.times { Events::Factory.create_activity(ticket, Event::CHANGED_STATE, @user.id) }
    Activities::Context.set(origin: 'system') do
      Events::Factory.create_activity(ticket, Event::CHANGED_STATE, @user.id)
    end
    assert_equal 2, calendar.call[:total]
  end

  test 'user comments count once regardless of mentions, system reference comments do not count' do
    ticket = raw_ticket
    comment = Comment.new(author: @user, repo: @repo, target: ticket, body: '@one @two')
    comment.save!(validate: false)
    assert_equal 1, calendar.call[:total]
    Events::Factory.create_activity(comment, Event::COMMENTED, @user.id)
    assert_equal 1, calendar.call[:total]
    Comment.create_commit_reference_comment(ticket, @user, 'a' * 40, 'reply #1')
    assert_equal 1, calendar.call[:total]
    assert_equal 'system', Event.where(target_type: 'Comment').order(:id).last.origin
  end

  test 'knowledge base visibility, explicit permission priority and soft deletion are reflected in SQL' do
    team = build_team
    role = TeamRole.create!(team:, name: 'KB member', permissions_1: 0, permissions_2: 0)
    TeamMember.create!(team:, user: @user, team_role: role)
    viewer_membership = TeamMember.create!(team:, user: @viewer, team_role: role)
    space_id = KbDocument.insert_all!([ { team_id: team.id, title: 'doc' } ]).rows.first.first
    entry_id = KbEntry.insert_all!([ { team_id: team.id, creator_id: @user.id, entry_type: 'Document',
      target_id: space_id, name: 'Doc', public: KbEntry::PRIVATE } ]).rows.first.first
    entry = KbEntry.find(entry_id)
    record(Event::CREATED, target: entry)
    assert_equal 0, calendar.call[:total]
    assert_equal 1, calendar(viewer: @user).call[:total]
    perm = KbEntryPermission.create!(entry_id:, target_type: 'User', target_id: @viewer.id, access_level: 'read')
    assert_equal 1, calendar(viewer: @viewer).call[:total]
    perm.update!(access_level: 'none')
    assert_equal 0, calendar(viewer: @viewer).call[:total]
    KbEntryPermission.create!(entry_id:, target_type: 'User', target_id: @viewer.id, access_level: 'read')
    assert_equal 0, calendar(viewer: @viewer).call[:total], 'the first explicit ACL keeps priority over duplicate grants'
    entry.update_column(:public, KbEntry::PUBLIC_READ)
    assert_equal 0, calendar.call[:total], 'KB routes are not available to anonymous viewers'
    assert_equal 1, calendar(viewer: @viewer).call[:total]
    viewer_membership.update_column(:active, false)
    assert_equal 0, calendar(viewer: @viewer).call[:total]
    entry.update_column(:deleted_at, Time.current)
    assert_equal 0, calendar.call[:total]
  end

  test 'calendar aggregation does not instantiate events, call Gitaly or enqueue jobs' do
    record(Event::CREATED, target: @repo)
    instantiated = []
    callback = ->(_name, _start, _finish, _id, payload) { instantiated << payload[:class_name] }
    enqueued = []
    enqueue_callback = ->(*args) { enqueued << args.last[:job] }
    stub_singleton_method(Gitaly::Client::CommitService, :new) { |*| raise 'must not visit Git' }
    ActiveSupport::Notifications.subscribed(enqueue_callback, /\Aenqueue(_at)?\.active_job\z/) do
      ActiveSupport::Notifications.subscribed(callback, 'instantiation.active_record') do
        assert_equal 1, calendar.call[:total]
        assert_equal [ 2026 ], calendar.years
      end
    end
    refute_includes instantiated, 'Event'
    assert_empty enqueued
  ensure
    restore_singleton_method(Gitaly::Client::CommitService, :new)
  end

  test 'commit processing keeps the commit author, marks internal effects and is retry safe' do
    commit = Struct.new(:id, :author_email, :authored_date) do
      def merge_commit? = false
    end.new('c' * 40, @user.email, Time.utc(2026, 11, 1))
    handled = []
    job = Git::ProcessCommitMessagesJob.new
    job.define_singleton_method(:pushed_commits) { [ commit ] }
    job.define_singleton_method(:process_commit_messages) do |actor, actual|
      handled << [ actor.id, actual.id, Activities::Context.origin ]
    end
    2.times { job.perform(@repo.id, GitObject::BLANK_SHA, commit.id) }
    assert_equal [ [ @user.id, commit.id, 'system' ] ], handled
    assert_equal 1, CommitMessageReceipt.where(user_id: @user.id, commit_sha: commit.id).count
    assert_nil Activities::Context.origin
  end

  test 'failed commit business processing rolls back the checkpoint and can retry' do
    commit = Struct.new(:id, :author_email, :authored_date) do
      def merge_commit? = false
    end.new('d' * 40, @user.email, Time.current)
    job = Git::ProcessCommitMessagesJob.new
    job.define_singleton_method(:pushed_commits) { [ commit ] }
    job.define_singleton_method(:process_commit_messages) { |*| raise IOError, 'interrupted' }
    assert_raises(IOError) { job.perform(@repo.id, GitObject::BLANK_SHA, commit.id) }
    assert_not CommitMessageReceipt.exists?(commit_sha: commit.id)
    job.define_singleton_method(:process_commit_messages) { |*| }
    job.perform(@repo.id, GitObject::BLANK_SHA, commit.id)
    assert CommitMessageReceipt.exists?(commit_sha: commit.id)
  end

  private

  def calendar(viewer: nil, year: 2026, timezone: 'Asia/Shanghai')
    Activities::ContributionCalendar.new(Activities::VisibleScope.new(viewer, author: @user).resolve,
      year:, timezone:, now: NOW)
  end

  def record(action, target: nil, at: Time.utc(2026, 11, 14, 2), origin: 'user')
    Event.insert_all!([ { author_id: @user.id, repo_id: @repo.id, action:, origin:,
      target_type: target&.class&.name, target_id: target&.id, created_at: at, updated_at: at } ])
  end

  # repo_id: the repository a team ticket is bound to (none by default)
  def raw_ticket(team: nil, repo_id: nil, at: Time.utc(2026, 11, 14, 2))
    states = TicketStateSet.create!(name: "States #{SecureRandom.hex(4)}")
    priorities = TicketPrioritySet.create!(name: "Priorities #{SecureRandom.hex(4)}")
    type = TicketType.insert_all!([ { name: 'Task', type_name: SecureRandom.hex(4), ident_key: SecureRandom.hex(4).upcase[0, 5],
      ticket_state_set_id: states.id, ticket_priority_set_id: priorities.id } ]).rows.first.first
    # insert_all skips the before_create hook, so the number is given explicitly
    id = Ticket.insert_all!([ { repo_id: repo_id || (team ? 0 : @repo.id), team_id: team&.id || 0,
      author_id: @user.id, updated_by_id: @viewer.id, field_set_id: type, ident_iid: 1,
      created_at: at, updated_at: at } ]).rows.first.first
    Ticket.find(id)
  end

  def build_team
    states = TicketStateSet.create!(name: "States #{SecureRandom.hex(4)}")
    priorities = TicketPrioritySet.create!(name: "Priorities #{SecureRandom.hex(4)}")
    id = Team.insert_all!([ { name: "Team #{SecureRandom.hex(4)}", path: SecureRandom.hex(4),
      complete_path: SecureRandom.hex(4), owner_id: @user.id,
      ticket_state_set_id: states.id, ticket_priority_set_id: priorities.id } ]).rows.first.first
    Team.find(id)
  end
end

class ContributionProfileTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.use_transactional_tests = true

  setup do
    setup_release_test_context
    host! 'gitskiff.test'
    @time = Time.utc(2026, 11, 13, 18)
    Event.create!(author: @user, repo: @repo, target: @repo, action: Event::CREATED, created_at: @time)
    Event.create!(author: @user, repo: @repo, target: @repo, action: Event::CLEARED, created_at: @time)
    Event.create!(author: @user, repo: @repo, target: @repo, action: Event::JOINED, created_at: @time)
    # Profiles, like every page, need signing in (a confirmed account)
    @user.confirm
    sign_in @user
  end

  teardown do
    Repo.set_callback(:commit, :after, :on_repo_commit)
    SystemSetting.reset_cache
  end

  test 'calendar count equals rendered daily details in the requested timezone' do
    get "/profile/#{@user.username}/contribution_calendar", params: { year: 2026, timezone: 'Asia/Shanghai' }
    assert_response :success
    result = response.parsed_body
    assert_equal 'Asia/Shanghai', result['timezone']
    assert_equal 2, result['contributions']['2026-11-14']
    get "/profile/#{@user.username}/events", params: { date: '2026-11-14', timezone: 'Asia/Shanghai' }
    assert_response :success
    assert_select '[data-event-id]', count: 2
    assert_includes response.body, I18n.l(Date.new(2026, 11, 14)), 'grouped under the Shanghai date'
    get "/profile/#{@user.username}/events", params: { date: '2026-11-14', timezone: 'UTC' }
    assert_select '[data-event-id]', count: 0
  end

  test 'malformed date and timezone are rejected without exposing raw SQL errors' do
    get "/profile/#{@user.username}/contribution_calendar", params: { timezone: 'unknown/zone' }
    assert_response :unprocessable_entity
    get "/profile/#{@user.username}/events", params: { date: '2026-99-99' }
    assert_response :unprocessable_entity
  end

  test 'calendar switch disables calendar endpoints and UI but preserves recording and feed' do
    setting = SystemSetting.find_or_initialize_by(key: 'general')
    setting.value = { 'show_contribution_calendar' => false }
    setting.save!
    SystemSetting.reset_cache
    get "/profile/#{@user.username}/contribution_calendar"
    assert_response :not_found
    get "/profile/#{@user.username}/contribution_years"
    assert_response :not_found
    get "/profile/#{@user.username}"
    assert_response :success
    assert_select '[data-user-profile-target="heatmap"]', count: 0
    assert_difference -> { Event.where(author: @user).count }, 1 do
      Event.create!(author: @user, repo: @repo, target: @repo, action: Event::CLEARED)
    end
    get "/profile/#{@user.username}/events"
    assert_response :success
    assert_select '[data-event-id]', count: 3
  end
end
