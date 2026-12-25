# frozen_string_literal: true

require 'test_helper'

# Branch and tag writes, and only those, mark a repository for the backup schedule.
class Git::MarkRepoChangedJobTest < ActiveSupport::TestCase
  setup { setup_release_test_context }

  teardown do
    RepoBackup.where(repo_id: @repo.id).delete_all
    teardown_release_test_context
  end

  test 'repo.push_code and repo.push_tag are the only events that mark a change' do
    marking = EventBus::Listeners::JOBS.select { |_key, jobs| jobs.include?('Git::MarkRepoChangedJob') }.keys
    assert_equal %w[repo.push_code repo.push_tag], marking.sort
  end

  # Every push event of a receipt carries skip_ci (its CI comes from
  # Cicd::PushTriggerJob): it must not take the marking listener with it
  test 'skip_ci drops the CI listener only' do
    assert_equal [ Cicd::TriggerJob, Git::MarkRepoChangedJob ], EventBus::Listeners.jobs_for('repo.push_code')
    assert_equal [ Git::MarkRepoChangedJob ], EventBus::Listeners.jobs_for('repo.push_code', skip_ci: true)
  end

  test 'the event of a push records the change once per repository' do
    event = NotifyEvent.create!(event_key: 'repo.push_code', repo_id: @repo.id, occurred_at: Time.current)
    2.times { Git::MarkRepoChangedJob.perform_now(event.id) }

    assert_equal 1, RepoBackup.where(repo_id: @repo.id).count
    backup = RepoBackup.find_by(repo_id: @repo.id)
    assert_equal @repo.disk_path, backup.disk_path
    assert backup.changed_at
  end

  test 'an unknown event or repository is ignored' do
    assert_nothing_raised { Git::MarkRepoChangedJob.perform_now(0) }
  end
end
