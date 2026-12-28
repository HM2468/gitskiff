# frozen_string_literal: true

# CI/CD v8 keeps only integrations, jobs, delivery events and check runs (main
# run + child checks). Report import, findings, tests, metrics, artifacts,
# steps, gate overrides, finding dismissals and deployment tracking were
# removed; see docs/design/cicd_design.md. `down` restores the structure, not data.
class DropUnusedCicdResultModels < ActiveRecord::Migration[8.1]
  DROPPED_TABLES = %i[
    check_findings check_test_results check_metrics check_artifacts check_reports check_steps
    check_finding_dismissals pr_gate_overrides deployment_pull_requests deployments deployment_environments
  ].freeze

  def up
    # deployments and deployment_environments reference each other, so drop with CASCADE.
    DROPPED_TABLES.each { |table| drop_table table, force: :cascade }

    remove_index :check_runs, name: 'uq_check_run_correlation_key'
    remove_index :check_runs, name: 'uq_check_run_external_attempt'
    %w[ck_check_runs_provider_data_object ck_check_runs_correlation_key_not_blank ck_check_runs_reports_state].each do |name|
      remove_check_constraint :check_runs, name:
    end
    remove_column :check_runs, :reports_state
    remove_column :check_runs, :correlation_key
    remove_column :check_runs, :provider_updated_at
    remove_column :check_runs, :provider_data

    remove_index :cicd_integrations, name: 'index_cicd_integrations_on_inbound_token'
    remove_check_constraint :cicd_integrations, name: 'ck_cicd_integrations_inbound_token_not_blank'
    remove_column :cicd_integrations, :inbound_token
  end

  def down
    restore_integration_token
    restore_run_columns
    restore_results
    restore_gates
    restore_deployments
    restore_relations
  end

  private

  def restore_integration_token
    add_column :cicd_integrations, :inbound_token, :string, limit: 64
    # 64 hex characters without requiring the pgcrypto extension.
    execute "UPDATE cicd_integrations SET inbound_token = md5(random()::text || id::text) || md5(random()::text || clock_timestamp()::text)"
    change_column_null :cicd_integrations, :inbound_token, false
    add_index :cicd_integrations, :inbound_token, unique: true
    not_blank :cicd_integrations, :inbound_token
  end

  def restore_run_columns
    add_column :check_runs, :correlation_key, :string, limit: 128
    add_column :check_runs, :provider_updated_at, :datetime
    add_column :check_runs, :reports_state, :string, null: false, default: 'pending', limit: 16
    add_column :check_runs, :provider_data, :jsonb, null: false, default: {}
    add_index :check_runs, [ :repo_id, :source_key, :correlation_key ], unique: true,
              where: 'correlation_key IS NOT NULL', name: 'uq_check_run_correlation_key'
    add_index :check_runs, [ :repo_id, :source_key, :kind, :external_id, :attempt ], unique: true,
              where: 'external_id IS NOT NULL', name: 'uq_check_run_external_attempt'
    json_object :check_runs, :provider_data
    not_blank :check_runs, :correlation_key
    check_enum :check_runs, :reports_state, %w[pending ready failed]
  end

  def restore_results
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

    { check_steps: %i[detail provider_data], check_reports: %i[detail], check_findings: %i[detail provider_data],
      check_test_results: %i[detail], check_metrics: %i[detail], check_artifacts: %i[detail] }.each do |table, columns|
      columns.each { |column| json_object table, column }
    end
    { check_steps: %i[external_id], check_reports: %i[report_key content_digest],
      check_findings: %i[finding_key tool_key fingerprint path], check_test_results: %i[case_key fingerprint],
      check_metrics: %i[key], check_artifacts: %i[artifact_key] }.each do |table, columns|
      columns.each { |column| not_blank table, column }
    end
    check_enum :check_steps, :status, %w[queued waiting in_progress completed]
    check_enum :check_steps, :conclusion, %w[success failure neutral warning cancelled skipped timed_out action_required error], nullable: true
    check :check_steps, :conclusion_lifecycle, "(status = 'completed' AND conclusion IS NOT NULL) OR (status <> 'completed' AND conclusion IS NULL)"
    check :check_steps, :attempt, 'attempt >= 1'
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
  end

  def restore_gates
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

    %i[check_finding_dismissals pr_gate_overrides].each do |table|
      json_object table, :detail
      check table, :expiry, 'expires_at IS NULL OR expires_at > created_at'
      check table, :revocation, 'revoked_at IS NULL OR revoked_at >= created_at'
    end
    %i[source_key tool_key fingerprint].each { |column| not_blank :check_finding_dismissals, column }
    %i[head_sha context_digest].each { |column| not_blank :pr_gate_overrides, column }
    check :check_finding_dismissals, :source, "source_key ~ '^(cicd_integration|reporter):[1-9][0-9]*$'"
    check_enum :pr_gate_overrides, :action, %w[bypass_merge mark_passed]
    check :pr_gate_overrides, :temporary_pass, "action <> 'mark_passed' OR expires_at IS NOT NULL"
    check :pr_gate_overrides, :digest, "context_digest ~ '^[0-9a-f]{64}$'"
  end

  def restore_deployments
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

    json_object :deployment_environments, :detail
    %i[detail provider_data].each { |column| json_object :deployments, column }
    not_blank :deployment_environments, :name
    %i[source_key sha external_id idempotency_key].each { |column| not_blank :deployments, column }
    check :deployments, :idempotent_identity, 'external_id IS NOT NULL OR idempotency_key IS NOT NULL'
    check :deployments, :source, "(integration_id IS NOT NULL AND source_key = 'cicd_integration:' || integration_id::text) OR (integration_id IS NULL AND source_key ~ '^reporter:[1-9][0-9]*$')"
    check :deployments, :external_id_bytes, 'external_id IS NULL OR octet_length(external_id) <= 1536'
    check_enum :deployments, :status, %w[queued in_progress success failure cancelled]
    check_enum :deployments, :membership_state, %w[pending ready failed]
    check :deployments, :success_at, "status <> 'success' OR (deployed_at IS NOT NULL AND finished_at IS NOT NULL)"
    check :deployments, :finished_at, "status NOT IN ('failure', 'cancelled') OR finished_at IS NOT NULL"
    check :deployments, :previous, 'previous_deployment_id IS NULL OR previous_deployment_id <> id'
  end

  def restore_relations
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

    %i[check_finding_dismissals deployment_environments deployments].each { |table| add_foreign_key table, :repos }
    %i[check_finding_dismissals pr_gate_overrides].each { |table| add_foreign_key table, :users }
    add_foreign_key :pr_gate_overrides, :pull_requests

    add_foreign_key :deployments, :cicd_integrations, column: :integration_id
    add_foreign_key :deployments, :users, column: :deployed_by_id
    add_foreign_key :deployments, :deployment_environments, column: [ :environment_id, :repo_id ],
                    primary_key: [ :id, :repo_id ], name: 'fk_deployment_repo_environment'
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

  def json_object(table, column)
    check table, "#{column}_object", "jsonb_typeof(#{column}) = 'object'"
  end

  def not_blank(table, column)
    check table, "#{column}_not_blank", "#{column} IS NULL OR btrim(#{column}) <> ''"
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
