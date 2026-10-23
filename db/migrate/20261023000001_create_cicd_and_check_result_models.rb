# frozen_string_literal: true

class CreateCicdAndCheckResultModels < ActiveRecord::Migration[8.1]
  def change
    create_integrations
    create_results
    create_gates
    create_deployments
    add_integrity_constraints
    add_relations
  end

  private

  def create_integrations
    create_table :cicd_integrations do |t|
      t.string :provider, null: false, limit: 32
      t.string :name, null: false, limit: 255
      t.string :scope_type, null: false, limit: 16
      t.bigint :scope_id
      t.string :inbound_token, null: false, limit: 64
      t.bigint :bot_user_id
      t.boolean :enabled, null: false, default: true
      t.jsonb :config, null: false, default: {}
      t.timestamps
    end
    add_index :cicd_integrations, [ :scope_type, :scope_id ]
    add_index :cicd_integrations, :inbound_token, unique: true
    add_index :cicd_integrations, :bot_user_id

    create_table :cicd_integration_repos do |t|
      t.bigint :integration_id, null: false
      t.bigint :repo_id, null: false
      t.string :binding_key, null: false, default: 'default', limit: 128
      t.string :external_project_id, limit: 255
      t.boolean :enabled, null: false, default: true
      t.jsonb :config, null: false, default: {}
      t.timestamps
    end
    add_index :cicd_integration_repos, [ :integration_id, :repo_id, :binding_key ], unique: true,
              name: 'uq_cicd_repo_binding'
    add_index :cicd_integration_repos, [ :integration_id, :external_project_id ], unique: true,
              where: 'external_project_id IS NOT NULL', name: 'uq_cicd_external_project'
    add_index :cicd_integration_repos, [ :id, :integration_id, :repo_id ], unique: true,
              name: 'uq_cicd_binding_identity'
    add_index :cicd_integration_repos, :repo_id

    create_table :cicd_integration_events do |t|
      t.bigint :integration_id, null: false
      t.bigint :repo_id
      t.string :direction, null: false, limit: 8
      t.string :delivery_id, limit: 255
      t.string :state, null: false, default: 'received', limit: 16
      t.integer :attempts, null: false, default: 0
      t.datetime :next_retry_at
      t.datetime :processed_at
      t.jsonb :request, null: false, default: {}
      t.jsonb :result, null: false, default: {}
      t.timestamps
    end
    add_index :cicd_integration_events, [ :integration_id, :direction, :delivery_id ], unique: true,
              where: 'delivery_id IS NOT NULL', name: 'uq_cicd_event_delivery'
    add_index :cicd_integration_events, [ :integration_id, :created_at ]
    add_index :cicd_integration_events, :repo_id
    add_index :cicd_integration_events, [ :state, :next_retry_at ], where: "state = 'failed'",
              name: 'idx_cicd_event_retry'
  end

  def create_results
    create_table :check_runs do |t|
      t.bigint :repo_id, null: false
      t.bigint :integration_id
      t.bigint :integration_repo_id
      t.bigint :pull_request_id
      t.bigint :parent_run_id
      t.bigint :triggered_by_id
      t.string :source_key, null: false, limit: 128
      t.string :check_key, null: false, limit: 255
      t.string :name, null: false, limit: 255
      t.string :kind, null: false, limit: 16
      t.string :head_sha, null: false, limit: 64
      t.string :base_sha, limit: 64
      t.string :ref, limit: 255
      t.string :external_id, limit: 512
      t.integer :attempt, null: false, default: 1
      t.string :idempotency_key, limit: 128
      t.string :correlation_key, limit: 128
      t.datetime :execution_created_at, null: false
      t.datetime :provider_updated_at
      t.string :status, null: false, limit: 16
      t.string :conclusion, limit: 16
      t.datetime :completed_at
      t.string :reports_state, null: false, default: 'pending', limit: 16
      t.jsonb :detail, null: false, default: {}
      t.jsonb :provider_data, null: false, default: {}
      t.timestamps
    end
    add_index :check_runs, [ :repo_id, :source_key, :kind, :external_id, :attempt ], unique: true,
              where: 'external_id IS NOT NULL', name: 'uq_check_run_external_attempt'
    %i[idempotency_key correlation_key].each do |key|
      add_index :check_runs, [ :repo_id, :source_key, key ], unique: true,
                where: "#{key} IS NOT NULL", name: "uq_check_run_#{key}"
    end
    add_index :check_runs, [ :repo_id, :head_sha, :source_key, :check_key, :execution_created_at, :attempt, :id ],
              name: 'idx_check_runs_latest_attempt'
    add_index :check_runs, [ :repo_id, :ref, :execution_created_at ], name: 'idx_check_runs_branch'
    add_index :check_runs, [ :id, :repo_id ], unique: true, name: 'uq_check_run_repo'
    %i[integration_id integration_repo_id pull_request_id parent_run_id triggered_by_id].each do |key|
      add_index :check_runs, key
    end

    create_table :check_steps do |t|
      t.bigint :run_id, null: false
      t.bigint :parent_id
      t.integer :position, null: false, default: 0
      t.string :external_id, limit: 255
      t.integer :attempt, null: false, default: 1
      t.string :status, null: false, limit: 16
      t.string :conclusion, limit: 16
      t.datetime :provider_updated_at
      t.jsonb :detail, null: false, default: {}
      t.jsonb :provider_data, null: false, default: {}
      t.timestamps
    end
    add_index :check_steps, [ :run_id, :parent_id, :position ]
    add_index :check_steps, [ :run_id, :external_id, :attempt ], unique: true,
              where: 'external_id IS NOT NULL', name: 'uq_check_step_attempt'
    add_index :check_steps, [ :id, :run_id ], unique: true, name: 'uq_check_step_run'

    create_table :check_reports do |t|
      t.bigint :run_id, null: false
      t.string :report_key, null: false, limit: 128
      t.string :format, null: false, limit: 32
      t.string :content_digest, null: false, limit: 64
      t.string :state, null: false, default: 'pending', limit: 16
      t.datetime :imported_at
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :check_reports, [ :run_id, :report_key ], unique: true
    add_index :check_reports, [ :state, :created_at ]
    add_index :check_reports, [ :id, :run_id ], unique: true, name: 'uq_check_report_run'

    create_table :check_findings do |t|
      t.bigint :run_id, null: false
      t.bigint :report_id, null: false
      t.bigint :step_id
      t.string :finding_key, null: false, limit: 128
      t.string :tool_key, null: false, limit: 128
      t.string :path, limit: 1024
      t.string :level, null: false, limit: 16
      t.string :severity, limit: 16
      t.string :fingerprint, limit: 128
      t.jsonb :detail, null: false, default: {}
      t.jsonb :provider_data, null: false, default: {}
      t.timestamps
    end
    add_index :check_findings, [ :report_id, :finding_key ], unique: true
    add_index :check_findings, [ :run_id, :tool_key, :fingerprint ], name: 'idx_check_findings_fingerprint'
    add_index :check_findings, [ :run_id, :severity ]
    add_index :check_findings, 'run_id, md5(path)', name: 'idx_check_findings_run_path_hash'
    add_index :check_findings, :step_id

    create_table :check_test_results do |t|
      t.bigint :run_id, null: false
      t.bigint :report_id, null: false
      t.bigint :step_id
      t.string :case_key, null: false, limit: 128
      t.string :result, null: false, limit: 16
      t.string :fingerprint, limit: 128
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :check_test_results, [ :report_id, :case_key ], unique: true
    add_index :check_test_results, [ :run_id, :result ]
    add_index :check_test_results, :fingerprint
    add_index :check_test_results, :step_id

    create_table :check_metrics do |t|
      t.bigint :run_id, null: false
      t.bigint :report_id, null: false
      t.string :key, null: false, limit: 128
      t.decimal :value, null: false, precision: 20, scale: 6
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :check_metrics, [ :run_id, :key ], unique: true
    add_index :check_metrics, :report_id

    create_table :check_artifacts do |t|
      t.bigint :run_id, null: false
      t.bigint :step_id
      t.string :artifact_key, null: false, limit: 128
      t.datetime :expires_at
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :check_artifacts, [ :run_id, :artifact_key ], unique: true
    add_index :check_artifacts, :expires_at
    add_index :check_artifacts, :step_id
  end

  def create_gates
    create_table :check_finding_dismissals do |t|
      t.bigint :repo_id, null: false
      t.string :source_key, null: false, limit: 128
      t.string :tool_key, null: false, limit: 128
      t.string :fingerprint, null: false, limit: 128
      t.bigint :user_id, null: false
      t.datetime :expires_at
      t.datetime :revoked_at
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :check_finding_dismissals, [ :repo_id, :source_key, :tool_key, :fingerprint ],
              unique: true, where: 'revoked_at IS NULL', name: 'uq_check_finding_active_dismissal'
    add_index :check_finding_dismissals, :expires_at, where: 'revoked_at IS NULL', name: 'idx_check_dismissal_expiry'
    add_index :check_finding_dismissals, :user_id

    create_table :pr_gate_overrides do |t|
      t.bigint :pull_request_id, null: false
      t.bigint :user_id, null: false
      t.string :head_sha, null: false, limit: 64
      t.string :action, null: false, limit: 32
      t.string :context_digest, null: false, limit: 64
      t.datetime :expires_at
      t.datetime :revoked_at
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :pr_gate_overrides, [ :pull_request_id, :head_sha ]
    add_index :pr_gate_overrides, :expires_at, where: 'revoked_at IS NULL'
    add_index :pr_gate_overrides, :user_id
    add_column :branch_protection_policies, :status_check_rules, :jsonb, null: false, default: {}
  end

  def create_deployments
    create_table :deployment_environments do |t|
      t.bigint :repo_id, null: false
      t.string :name, null: false, limit: 64
      t.bigint :current_deployment_id
      t.jsonb :detail, null: false, default: {}
      t.timestamps
    end
    add_index :deployment_environments, [ :repo_id, :name ], unique: true
    add_index :deployment_environments, [ :id, :repo_id ], unique: true, name: 'uq_deployment_environment_repo'
    add_index :deployment_environments, :current_deployment_id, unique: true,
              where: 'current_deployment_id IS NOT NULL', name: 'uq_environment_current_deployment'

    create_table :deployments do |t|
      t.bigint :repo_id, null: false
      t.bigint :environment_id, null: false
      t.bigint :integration_id
      t.string :source_key, null: false, limit: 128
      t.bigint :run_id
      t.bigint :previous_deployment_id
      t.bigint :deployed_by_id
      t.string :sha, null: false, limit: 64
      t.string :external_id, limit: 512
      t.string :idempotency_key, limit: 128
      t.string :status, null: false, limit: 16
      t.datetime :deployed_at
      t.datetime :finished_at
      t.datetime :provider_updated_at
      t.string :membership_state, null: false, default: 'pending', limit: 16
      t.jsonb :detail, null: false, default: {}
      t.jsonb :provider_data, null: false, default: {}
      t.timestamps
    end
    %i[external_id idempotency_key].each do |key|
      add_index :deployments, [ :repo_id, :source_key, key ], unique: true,
                where: "#{key} IS NOT NULL", name: "uq_deployment_#{key}"
    end
    add_index :deployments, [ :environment_id, :deployed_at, :id ], name: 'idx_deployments_environment_history'
    add_index :deployments, [ :repo_id, :sha ]
    add_index :deployments, [ :id, :environment_id ], unique: true, name: 'uq_deployment_environment'
    %i[integration_id run_id previous_deployment_id deployed_by_id].each { |key| add_index :deployments, key }

    create_table :deployment_pull_requests do |t|
      t.bigint :deployment_id, null: false
      t.bigint :pull_request_id, null: false
      t.timestamps
    end
    add_index :deployment_pull_requests, [ :deployment_id, :pull_request_id ], unique: true,
              name: 'uq_deployment_pull_request'
    add_index :deployment_pull_requests, :pull_request_id
  end

  def add_integrity_constraints
    {
      cicd_integrations: %i[config], cicd_integration_repos: %i[config],
      cicd_integration_events: %i[request result], check_runs: %i[detail provider_data],
      check_steps: %i[detail provider_data], check_reports: %i[detail],
      check_findings: %i[detail provider_data], check_test_results: %i[detail],
      check_metrics: %i[detail], check_artifacts: %i[detail],
      check_finding_dismissals: %i[detail], pr_gate_overrides: %i[detail],
      branch_protection_policies: %i[status_check_rules], deployment_environments: %i[detail],
      deployments: %i[detail provider_data]
    }.each do |table, columns|
      columns.each { |column| check(table, "#{column}_object", "jsonb_typeof(#{column}) = 'object'") }
    end

    {
      cicd_integrations: %i[provider name inbound_token],
      cicd_integration_repos: %i[binding_key external_project_id],
      cicd_integration_events: %i[delivery_id],
      check_runs: %i[source_key check_key name head_sha base_sha external_id idempotency_key correlation_key],
      check_steps: %i[external_id], check_reports: %i[report_key content_digest],
      check_findings: %i[finding_key tool_key fingerprint path], check_test_results: %i[case_key fingerprint],
      check_metrics: %i[key], check_artifacts: %i[artifact_key],
      check_finding_dismissals: %i[source_key tool_key fingerprint],
      pr_gate_overrides: %i[head_sha context_digest], deployment_environments: %i[name],
      deployments: %i[source_key sha external_id idempotency_key]
    }.each do |table, columns|
      columns.each { |column| check(table, "#{column}_not_blank", "#{column} IS NULL OR btrim(#{column}) <> ''") }
    end

    check_enum :cicd_integrations, :scope_type, %w[global team repo]
    check :cicd_integrations, :scope, "(scope_type = 'global' AND scope_id IS NULL) OR (scope_type IN ('team', 'repo') AND scope_id IS NOT NULL AND scope_id > 0)"
    check_enum :cicd_integration_events, :direction, %w[in out]
    check_enum :cicd_integration_events, :state, %w[received processing processed ignored failed]
    check :cicd_integration_events, :attempts, 'attempts >= 0'

    check_enum :check_runs, :kind, %w[pipeline check status analysis review]
    check_enum :check_runs, :reports_state, %w[pending ready failed]
    %i[check_runs check_steps].each do |table|
      check_enum table, :status, %w[queued waiting in_progress completed]
      check_enum table, :conclusion, %w[success failure neutral warning cancelled skipped timed_out action_required error], nullable: true
      check table, :conclusion_lifecycle, "(status = 'completed' AND conclusion IS NOT NULL) OR (status <> 'completed' AND conclusion IS NULL)"
      check table, :attempt, 'attempt >= 1'
    end
    check :check_runs, :completed_at, "status <> 'completed' OR completed_at IS NOT NULL"
    check :check_runs, :binding, 'integration_repo_id IS NULL OR integration_id IS NOT NULL'
    check :check_runs, :parent, 'parent_run_id IS NULL OR parent_run_id <> id'
    check :check_steps, :position, 'position >= 0'
    check :check_steps, :parent, 'parent_id IS NULL OR parent_id <> id'
    check_enum :check_reports, :format, %w[sarif junit codeclimate metrics annotations]
    check_enum :check_reports, :state, %w[pending importing ready failed]
    check :check_reports, :digest, "content_digest ~ '^[0-9a-f]{64}$'"
    check :check_reports, :ready_at, "state <> 'ready' OR imported_at IS NOT NULL"
    check_enum :check_findings, :level, %w[notice warning failure]
    check_enum :check_findings, :severity, %w[info low medium high critical], nullable: true
    check_enum :check_test_results, :result, %w[passed failed error skipped]
    check :check_metrics, :finite_value, "value NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)"

    %i[check_runs deployments].each do |table|
      check table, :idempotent_identity, 'external_id IS NOT NULL OR idempotency_key IS NOT NULL'
      check table, :source, "(integration_id IS NOT NULL AND source_key = 'cicd_integration:' || integration_id::text) OR (integration_id IS NULL AND source_key ~ '^reporter:[1-9][0-9]*$')"
      check table, :external_id_bytes, 'external_id IS NULL OR octet_length(external_id) <= 1536'
    end
    check :check_finding_dismissals, :source, "source_key ~ '^(cicd_integration|reporter):[1-9][0-9]*$'"
    %i[check_finding_dismissals pr_gate_overrides].each do |table|
      check table, :expiry, 'expires_at IS NULL OR expires_at > created_at'
      check table, :revocation, 'revoked_at IS NULL OR revoked_at >= created_at'
    end
    check_enum :pr_gate_overrides, :action, %w[bypass_merge mark_passed]
    check :pr_gate_overrides, :temporary_pass, "action <> 'mark_passed' OR expires_at IS NOT NULL"
    check :pr_gate_overrides, :digest, "context_digest ~ '^[0-9a-f]{64}$'"
    check_enum :deployments, :status, %w[queued in_progress success failure cancelled]
    check_enum :deployments, :membership_state, %w[pending ready failed]
    check :deployments, :success_at, "status <> 'success' OR (deployed_at IS NOT NULL AND finished_at IS NOT NULL)"
    check :deployments, :finished_at, "status NOT IN ('failure', 'cancelled') OR finished_at IS NOT NULL"
    check :deployments, :previous, 'previous_deployment_id IS NULL OR previous_deployment_id <> id'
  end

  def add_relations
    add_foreign_key :cicd_integrations, :users, column: :bot_user_id
    %i[cicd_integration_repos cicd_integration_events check_runs deployments].each do |table|
      add_foreign_key table, :cicd_integrations, column: :integration_id
    end
    %i[cicd_integration_repos cicd_integration_events check_runs check_finding_dismissals deployment_environments deployments].each do |table|
      add_foreign_key table, :repos
    end
    add_foreign_key :check_runs, :cicd_integration_repos,
                    column: [ :integration_repo_id, :integration_id, :repo_id ],
                    primary_key: [ :id, :integration_id, :repo_id ], name: 'fk_check_run_binding'
    add_foreign_key :check_runs, :pull_requests
    add_foreign_key :check_runs, :users, column: :triggered_by_id
    add_foreign_key :check_runs, :check_runs, column: [ :parent_run_id, :repo_id ],
                    primary_key: [ :id, :repo_id ], name: 'fk_check_run_parent'

    %i[check_steps check_reports check_findings check_test_results check_metrics check_artifacts].each do |table|
      add_foreign_key table, :check_runs, column: :run_id, on_delete: :cascade
    end
    add_foreign_key :check_steps, :check_steps, column: [ :parent_id, :run_id ],
                    primary_key: [ :id, :run_id ], name: 'fk_check_step_parent'
    %i[check_findings check_test_results check_metrics].each do |table|
      add_foreign_key table, :check_reports, column: [ :report_id, :run_id ],
                      primary_key: [ :id, :run_id ], on_delete: :cascade, name: "fk_#{table}_report"
    end
    %i[check_findings check_test_results check_artifacts].each do |table|
      add_foreign_key table, :check_steps, column: [ :step_id, :run_id ],
                      primary_key: [ :id, :run_id ], name: "fk_#{table}_step"
    end
    %i[check_finding_dismissals pr_gate_overrides].each { |table| add_foreign_key table, :users }
    add_foreign_key :pr_gate_overrides, :pull_requests

    add_foreign_key :deployments, :users, column: :deployed_by_id
    add_foreign_key :deployments, :deployment_environments, column: [ :environment_id, :repo_id ],
                    primary_key: [ :id, :repo_id ], name: 'fk_deployment_repo_environment'
    # Nullify only run_id when results expire; the composite FK still checks repository ownership.
    add_foreign_key :deployments, :check_runs, column: :run_id, on_delete: :nullify
    add_foreign_key :deployments, :check_runs, column: [ :run_id, :repo_id ],
                    primary_key: [ :id, :repo_id ], name: 'fk_deployment_run_repo'
    add_foreign_key :deployments, :deployments, column: [ :previous_deployment_id, :environment_id ],
                    primary_key: [ :id, :environment_id ], name: 'fk_deployment_previous'
    add_foreign_key :deployment_environments, :deployments,
                    column: [ :current_deployment_id, :id ], primary_key: [ :id, :environment_id ],
                    name: 'fk_environment_current_deployment'
    add_foreign_key :deployment_pull_requests, :deployments, column: :deployment_id, on_delete: :cascade
    add_foreign_key :deployment_pull_requests, :pull_requests
  end

  def check(table, key, expression)
    add_check_constraint table, expression, name: "ck_#{table}_#{key}"
  end

  def check_enum(table, column, values, nullable: false)
    expression = "#{column} IN (#{values.map { |value| "'#{value}'" }.join(', ')})"
    expression = "#{column} IS NULL OR (#{expression})" if nullable
    check table, column, expression
  end
end
