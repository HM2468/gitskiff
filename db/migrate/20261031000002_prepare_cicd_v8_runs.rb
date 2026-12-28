# frozen_string_literal: true

# CI/CD v8 slice S1 (docs/design/cicd_design.md): the per-trigger callback token
# digest on main runs, job names unique among a repository's enabled jobs,
# the trigger path no longer unique per integration, check runs narrowed to
# integration-sourced main runs and checks, and the v8 config / detail keys.
#
# Encrypted secrets are renamed in SQL: Active Record Encryption ciphertext is
# not bound to its key name, so webhook_secret keeps decrypting as
# signing_secret. Keys v8 no longer declares are dropped, since JsonbFields
# rejects undeclared keys on every later save.
class PrepareCicdV8Runs < ActiveRecord::Migration[8.1]
  OLD_KINDS = %w[pipeline check status analysis review].freeze
  DROPPED_INTEGRATION_KEYS = %w[api_token_secret credentials_ref settings last_event_at].freeze
  DROPPED_DETAIL_KEYS = %w[run_number title actions queued_at tested_sha].freeze
  TRIGGER_EVENTS = %w[pull_request push rerun].freeze

  def up
    add_column :check_runs, :callback_token_digest, :string, limit: 64
    add_check_constraint :check_runs, "callback_token_digest IS NULL OR callback_token_digest ~ '^[0-9a-f]{64}$'",
                         name: 'ck_check_runs_callback_token_digest'
    add_check_constraint :check_runs, "callback_token_digest IS NULL OR kind = 'pipeline'",
                         name: 'ck_check_runs_callback_token_kind'

    remove_check_constraint :check_runs, name: 'ck_check_runs_kind'
    add_check_constraint :check_runs, "kind IN ('pipeline', 'check')", name: 'ck_check_runs_kind'
    remove_check_constraint :check_runs, name: 'ck_check_runs_source'
    add_check_constraint :check_runs, "integration_id IS NOT NULL AND source_key = 'cicd_integration:' || integration_id",
                         name: 'ck_check_runs_source'

    remove_index :cicd_integration_repos, name: 'uq_cicd_external_project'
    add_index :cicd_integration_repos, %i[repo_id binding_key], unique: true, where: 'enabled',
              name: 'uq_cicd_enabled_job_name'

    execute <<~SQL
      UPDATE cicd_integrations
      SET config = (config - 'webhook_secret' - #{sql_keys(DROPPED_INTEGRATION_KEYS)})
        || CASE WHEN config ? 'webhook_secret' THEN jsonb_build_object('signing_secret', config -> 'webhook_secret')
           ELSE '{}'::jsonb END
    SQL
    # v7 stored the Jenkins job path here; v8 stores a trigger path appended to
    # the integration's base URL, so a v7 value cannot be kept
    execute <<~SQL
      UPDATE cicd_integration_repos
      SET config = config - 'settings',
          external_project_id = CASE WHEN external_project_id LIKE '/%' THEN external_project_id END
    SQL
    execute <<~SQL
      UPDATE check_runs
      SET detail = (detail - 'external_url' - #{sql_keys(DROPPED_DETAIL_KEYS)})
        || CASE WHEN detail ? 'external_url' THEN jsonb_build_object('details_url', detail -> 'external_url')
           ELSE '{}'::jsonb END
    SQL
    execute <<~SQL
      UPDATE check_runs SET detail = detail - 'trigger_event'
      WHERE detail ? 'trigger_event' AND detail ->> 'trigger_event' NOT IN (#{TRIGGER_EVENTS.map { |e| quote(e) }.join(', ')})
    SQL
  end

  def down
    execute <<~SQL
      UPDATE check_runs
      SET detail = (detail - 'details_url' - 'requested_checks' - 'dispatch' - 'dispatched_at' - 'last_callback_at' - 'token_salt')
        || CASE WHEN detail ? 'details_url' THEN jsonb_build_object('external_url', detail -> 'details_url')
           ELSE '{}'::jsonb END
    SQL
    execute <<~SQL
      UPDATE cicd_integration_repos SET config = config - 'checks' - 'events' - 'timeout_minutes'
    SQL
    execute <<~SQL
      UPDATE cicd_integrations
      SET config = (config - 'signing_secret' - 'auth_token_secret')
        || CASE WHEN config ? 'signing_secret' THEN jsonb_build_object('webhook_secret', config -> 'signing_secret')
           ELSE '{}'::jsonb END
    SQL

    remove_index :cicd_integration_repos, name: 'uq_cicd_enabled_job_name'
    add_index :cicd_integration_repos, %i[integration_id external_project_id], unique: true,
              where: 'external_project_id IS NOT NULL', name: 'uq_cicd_external_project'

    remove_check_constraint :check_runs, name: 'ck_check_runs_source'
    add_check_constraint :check_runs,
                         "integration_id IS NOT NULL AND source_key = 'cicd_integration:' || integration_id " \
                         "OR integration_id IS NULL AND source_key ~ '^reporter:[1-9][0-9]*$'",
                         name: 'ck_check_runs_source'
    remove_check_constraint :check_runs, name: 'ck_check_runs_kind'
    add_check_constraint :check_runs, "kind IN (#{OLD_KINDS.map { |kind| quote(kind) }.join(', ')})", name: 'ck_check_runs_kind'

    remove_check_constraint :check_runs, name: 'ck_check_runs_callback_token_kind'
    remove_check_constraint :check_runs, name: 'ck_check_runs_callback_token_digest'
    remove_column :check_runs, :callback_token_digest
  end

  private

  def sql_keys(keys) = keys.map { |key| quote(key) }.join(' - ')

  def quote(value) = connection.quote(value)
end
