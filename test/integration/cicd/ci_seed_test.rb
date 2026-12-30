# frozen_string_literal: true

require_relative '../../test_helper'
require 'tmpdir'
require 'rake'

# bin/rails ci:seed (lib/tasks/ci_seed.rake), the development setup of the
# local Jenkins stack: run twice against a fixture repository, it leaves one
# v8 integration with a signing secret shared with Jenkins, the job "ci", the
# Jenkins host allowed for outbound triggers, and one protection policy.
# Changes the cicd system setting, hence the settings stage of the plan.
class CicdCiSeedIntegrationTest < IntegrationTests::TestCase
  load Rails.root.join('lib/tasks/ci_seed.rake') unless defined?(CiSeed)

  def test_seeding_twice_sets_up_both_sides_once
    team = IntegrationTests::Fixtures.create_team('itest-ci-seed')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-ci-seed', user: administrator)
    previous_hosts = SystemSetting.find_by(key: 'cicd')&.value
    Dir.mktmpdir do |dir|
      env = { 'CI_SEED_REPO' => repo.path_with_namespace, 'CI_SEED_DIR' => dir, 'JENKINS_URL' => 'http://jenkins.itest:8080',
              'CI_SEED_PIPELINES' => '' }
      with_env(env) do
        capture_io { 2.times { CiSeed.seed! } }
      end

      integration = Cicd::Integration.where(scope_type: 'team', scope_id: team.id).sole
      assert_equal 'http://jenkins.itest:8080', integration.base_url
      assert_equal File.read(File.join(dir, 'signing_secret')), integration.secret_value(:config, :signing_secret)
      job = integration.integration_repos.sole
      assert_equal [ 'ci', '/generic-webhook-trigger/invoke?token=gitskiff-ci', true ], [ job.binding_key, job.trigger_path, job.enabled? ]
      assert_equal %w[lint i18n api-docs go-test test], job.check_keys
      assert_equal %w[pull_request], job.events
      assert Cicd::AllowedHosts.current.allowed?('jenkins.itest'), 'the Jenkins host is allowed for triggers'

      policy = repo.branch_protection_policies.sole
      assert_equal %w[ci/lint ci/i18n ci/test], policy.status_check_rules['required_checks']
      assert policy.require_status_checks? && policy.require_code_owner_review?
      assert_equal [ [ 'exact', repo.default_branch ] ], policy.targets.map { |target| [ target.target_type, target.pattern ] }

      assert_equal %w[git_token git_username pipelines repo_url signing_secret], Dir.children(dir).sort
      assert_empty File.read(File.join(dir, 'pipelines'))
      assert_equal "http://#{Settings.gitskiff.host}/#{repo.path_with_namespace}.git", File.read(File.join(dir, 'repo_url'))
    end
  ensure
    setting = SystemSetting.find_by(key: 'cicd')
    setting&.update!(value: previous_hosts || {})
  end

  def test_extra_pipelines_get_their_own_job
    team = IntegrationTests::Fixtures.create_team('itest-ci-extra')
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-ci-extra', user: administrator)
    extra = IntegrationTests::Fixtures.create_repo(team, path: 'itest-ci-other', user: administrator)
    previous_hosts = SystemSetting.find_by(key: 'cicd')&.value
    Dir.mktmpdir do |dir|
      env = { 'CI_SEED_REPO' => repo.path_with_namespace, 'CI_SEED_DIR' => dir, 'JENKINS_URL' => 'http://jenkins.itest:8080',
              'CI_SEED_PIPELINES' => "#{extra.path_with_namespace}:lint,test" }
      with_env(env) do
        capture_io { 2.times { CiSeed.seed! } }
      end

      integration = Cicd::Integration.where(scope_type: 'team', scope_id: team.id).sole
      assert_equal 2, integration.integration_repos.count
      job = integration.integration_repos.find_by!(repo: extra)
      assert_equal '/generic-webhook-trigger/invoke?token=itest-ci-other-ci', job.trigger_path
      assert_equal %w[lint test], job.check_keys
      assert_equal %w[pull_request push], job.events
      assert_empty extra.branch_protection_policies
      assert_match(/\Aitest-ci-other \S+\.git \S+\n\z/, File.read(File.join(dir, 'pipelines')))
    end
  ensure
    setting = SystemSetting.find_by(key: 'cicd')
    setting&.update!(value: previous_hosts || {})
  end

  private

  def with_env(values)
    saved = values.keys.to_h { |key| [ key, ENV[key] ] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end
end
