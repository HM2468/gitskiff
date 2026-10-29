# frozen_string_literal: true

# Never replace application classes or connections inside a booted Rails suite.
return if defined?(Rails.application) && Rails.application

# Standalone tests: PostgreSQL session-local fixture tables, no Rails boot,
# dotenv, application database configuration, or migration execution.
require_relative 'cicd_model_helper'
require 'pg'
require 'kaminari/activerecord'
require_relative '../../app/lib/page_sizes'
require_relative '../../app/models/concerns/repo_cicd'
require_relative '../../app/services/cicd/repository_access'
require_relative '../../app/services/cicd/configuration'
require_relative '../../app/services/cicd/http_url'
require_relative '../../app/models/concerns/team_role_rule'
require_relative '../../app/models/concerns/team_builtin_roles'
require_relative '../../app/models/team_role'

ActiveRecord::Base.establish_connection(adapter: 'postgresql', database: 'postgres', pool: 1)
ActiveRecord::Base.belongs_to_required_by_default = true
ActiveRecord::Encryption.configure(primary_key: 'test-only-' + 'a' * 32,
  deterministic_key: 'test-only-' + 'b' * 32, key_derivation_salt: 'test-only-' + 'c' * 32)

class Namespace < ActiveRecord::Base
  def team? = kind == 'team'
end

class Team < ActiveRecord::Base
  def member(user) = user
  def setting_scope_allowed?(user, scope) = scope == :cicd && user&.configuration_allowed?
end

class User < ActiveRecord::Base
  def active? = true
  def super_admin? = false
end

class PullRequest < ActiveRecord::Base
end

class Repo < ActiveRecord::Base
  include RepoCicd
  belongs_to :namespace
  has_many :cicd_integration_repos, class_name: 'Cicd::IntegrationRepo'
  has_many :check_runs, class_name: 'Checks::Run'
  has_many :deployments

  def path_with_namespace = "#{namespace.complete_path}/#{path}"
end

module CicdUiFixtures
  def setup_cicd_fixtures
    connection = ActiveRecord::Base.connection
    connection.begin_transaction(joinable: false)
    connection.execute('SET LOCAL search_path TO pg_temp, public')
    definitions = {
      users: 'name text, configuration_allowed boolean DEFAULT false', teams: 'name text, path text, complete_path text', namespaces: 'kind text, entity_id bigint, complete_path text', pull_requests: 'repo_id bigint',
      repos: 'name text, path text, namespace_id bigint, team_id bigint, type text',
      cicd_integrations: 'provider text, name text, scope_type text, scope_id bigint, inbound_token text, bot_user_id bigint, enabled boolean DEFAULT true, config jsonb DEFAULT \'{}\'',
      cicd_integration_repos: 'repo_id bigint, integration_id bigint, binding_key text, external_project_id text, enabled boolean DEFAULT true, config jsonb DEFAULT \'{}\'',
      check_runs: 'repo_id bigint, integration_id bigint, integration_repo_id bigint, pull_request_id bigint, parent_run_id bigint, triggered_by_id bigint, source_key text, check_key text, name text, kind text, head_sha text, base_sha text, ref text, external_id text, attempt integer DEFAULT 1, idempotency_key text, correlation_key text, execution_created_at timestamp, provider_updated_at timestamp, status text, conclusion text, completed_at timestamp, reports_state text DEFAULT \'pending\', detail jsonb DEFAULT \'{}\', provider_data jsonb DEFAULT \'{}\'',
      check_reports: 'run_id bigint, report_key text, format text, content_digest text, state text DEFAULT \'pending\', imported_at timestamp, detail jsonb DEFAULT \'{}\'',
      check_steps: 'run_id bigint, parent_id bigint, position integer DEFAULT 0, external_id text, attempt integer DEFAULT 1, status text, conclusion text, provider_updated_at timestamp, detail jsonb DEFAULT \'{}\', provider_data jsonb DEFAULT \'{}\'',
      check_artifacts: 'run_id bigint, step_id bigint, artifact_key text, expires_at timestamp, detail jsonb DEFAULT \'{}\'',
      check_findings: 'run_id bigint, report_id bigint, step_id bigint, finding_key text, tool_key text, path text, level text, severity text, fingerprint text, detail jsonb DEFAULT \'{}\', provider_data jsonb DEFAULT \'{}\'',
      check_test_results: 'run_id bigint, report_id bigint, step_id bigint, case_key text, result text, fingerprint text, detail jsonb DEFAULT \'{}\'',
      check_metrics: 'run_id bigint, report_id bigint, key text, value numeric, detail jsonb DEFAULT \'{}\'',
      deployment_environments: 'repo_id bigint, name text, current_deployment_id bigint, detail jsonb DEFAULT \'{}\'',
      deployments: 'repo_id bigint, environment_id bigint, integration_id bigint, run_id bigint, deployed_by_id bigint, previous_deployment_id bigint, source_key text, sha text, external_id text, idempotency_key text, status text, deployed_at timestamp, finished_at timestamp, provider_updated_at timestamp, membership_state text DEFAULT \'pending\', detail jsonb DEFAULT \'{}\', provider_data jsonb DEFAULT \'{}\''
    }
    definitions.each do |table, columns|
      connection.execute("CREATE TEMPORARY TABLE #{table} (id bigserial PRIMARY KEY, #{columns}, created_at timestamp, updated_at timestamp) ON COMMIT DROP")
    end
    connection.schema_cache.clear!
    [ User, Team, Namespace, Repo, Cicd::Integration, Cicd::IntegrationRepo, Checks::Run,
      Checks::Report, Checks::Step, Checks::Artifact, Checks::Finding, Checks::TestResult, Checks::Metric,
      DeploymentEnvironment, Deployment ].each(&:reset_column_information)
    I18n.load_path = Dir[File.expand_path('../..', __dir__) + '/config/locales/{en,zh-CN}.yml']
    I18n.available_locales = [ :en, :'zh-CN' ]
    I18n.locale = :en
    @team = Team.create!(name: 'Team', path: 'team', complete_path: 'team')
    @namespace = Namespace.create!(kind: 'team', entity_id: @team.id, complete_path: 'team')
    @repo = Repo.create!(name: 'App', path: 'app', namespace: @namespace, team_id: @team.id)
    @integration = Cicd::Integration.create!(provider: 'jenkins', name: 'Local', scope_type: 'team', scope_id: @team.id)
    @binding = @integration.integration_repos.create!(repo: @repo, binding_key: 'tests', external_project_id: 'folder/tests')
  end

  def teardown_cicd_fixtures
    ActiveRecord::Base.connection.rollback_transaction
    ActiveRecord::Base.connection.schema_cache.clear!
  end

  def build_run(**attributes)
    Checks::Run.new({ repo: @repo, integration: @integration, integration_repo: @binding,
      source_key: "cicd_integration:#{@integration.id}", check_key: 'tests', name: 'Tests', kind: 'check',
      head_sha: 'a' * 40, idempotency_key: SecureRandom.uuid, execution_created_at: Time.current,
      status: 'queued', reports_state: 'pending' }.merge(attributes))
  end
end

class CicdUiTestCase < Minitest::Test
  include CicdUiFixtures
  def setup = setup_cicd_fixtures
  def teardown = teardown_cicd_fixtures
end
