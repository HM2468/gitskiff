# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_10_25_000000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "access_logs", id: :serial, comment: "Repository access statistics log", force: :cascade do |t|
    t.string "access_type", null: false
    t.datetime "created_at", precision: nil
    t.integer "day", null: false
    t.integer "month", null: false
    t.integer "repo_id", default: 0
    t.integer "team_id", default: 0
    t.datetime "updated_at", precision: nil
    t.integer "user_id", default: 0
    t.integer "year", null: false
    t.index ["repo_id", "access_type", "created_at", "user_id"], name: "idx_access_log_repo_type_created_user"
    t.index ["repo_id", "access_type", "year", "month", "day", "user_id"], name: "idx_access_log_repo_type_year_month_day_user", unique: true
    t.index ["team_id", "created_at", "access_type"], name: "idx_access_log_team_created_type"
  end

  create_table "access_secret_keys", id: :serial, comment: "API authentication secret keys", force: :cascade do |t|
    t.string "app_key", null: false
    t.datetime "created_at", precision: nil
    t.integer "failed_count", default: 0
    t.text "private_key"
    t.text "public_key"
    t.integer "succeed_count", default: 0
    t.datetime "updated_at", precision: nil
    t.index ["app_key"], name: "uq_access_key_app_key", unique: true
  end

  create_table "attach_files", id: :serial, comment: "Attachments", force: :cascade do |t|
    t.integer "attachable_id"
    t.string "attachable_type"
    t.datetime "created_at", precision: nil
    t.integer "download_count"
    t.string "ext"
    t.string "name"
    t.integer "node_id", default: 0, null: false
    t.string "remote_file_name", default: ""
    t.integer "repo_id", default: 0
    t.integer "size"
    t.integer "team_id", default: 0, null: false
    t.string "type"
    t.datetime "updated_at", precision: nil
    t.string "url"
    t.integer "user_id"
    t.string "version"
    t.index ["attachable_id", "attachable_type"], name: "idx_attach_id_type"
    t.index ["node_id"], name: "idx_attach_node_id"
    t.index ["repo_id"], name: "idx_attach_repo"
    t.index ["team_id"], name: "idx_attach_team"
  end

  create_table "branch_protection_exceptions", force: :cascade do |t|
    t.string "branch_name", null: false
    t.datetime "created_at", null: false
    t.string "exception_type", null: false
    t.bigint "policy_id", null: false
    t.bigint "repo_id", null: false
    t.datetime "updated_at", null: false
    t.index ["policy_id"], name: "idx_bpe_policy"
    t.index ["repo_id", "branch_name"], name: "idx_bpe_repo_branch"
    t.index ["repo_id", "policy_id", "branch_name"], name: "idx_bpe_unique_repo_policy_branch", unique: true
    t.index ["repo_id"], name: "index_branch_protection_exceptions_on_repo_id"
  end

  create_table "branch_protection_policies", force: :cascade do |t|
    t.string "approval_strategy", default: "count", null: false
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.string "merge_permission", default: "admins", null: false
    t.string "name", null: false
    t.string "push_permission", default: "no_one", null: false
    t.bigint "repo_id", null: false
    t.boolean "require_all_conversations_resolved", default: false, null: false
    t.boolean "require_code_owner_review", default: false, null: false
    t.boolean "require_pull_request", default: false, null: false
    t.boolean "require_status_checks", default: false, null: false
    t.integer "required_approval_count", default: 0, null: false
    t.integer "required_approval_score", default: 0, null: false
    t.jsonb "required_status_check_contexts", default: [], null: false
    t.string "state", default: "active", null: false
    t.boolean "strict_status_checks", default: false, null: false
    t.datetime "updated_at", null: false
    t.jsonb "status_check_rules", default: {}, null: false
    t.index ["created_by_id"], name: "index_branch_protection_policies_on_created_by_id"
    t.index ["repo_id", "state"], name: "idx_bpp_repo_state"
    t.index ["repo_id"], name: "index_branch_protection_policies_on_repo_id"
    t.check_constraint "jsonb_typeof(status_check_rules) = 'object'::text", name: "ck_branch_protection_policies_status_check_rules_object"
  end

  create_table "branch_protection_policy_members", force: :cascade do |t|
    t.integer "approval_weight", default: 1, null: false
    t.datetime "created_at", null: false
    t.string "permission_type", null: false
    t.bigint "policy_id", null: false
    t.bigint "repo_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["policy_id", "permission_type", "user_id"], name: "idx_bppm_unique_policy_permission_user", unique: true
    t.index ["policy_id"], name: "idx_bppm_policy"
    t.index ["repo_id", "user_id"], name: "idx_bppm_repo_user"
    t.index ["repo_id"], name: "index_branch_protection_policy_members_on_repo_id"
    t.index ["user_id"], name: "index_branch_protection_policy_members_on_user_id"
  end

  create_table "branch_protection_targets", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "normalized_pattern", null: false
    t.string "pattern", null: false
    t.bigint "policy_id", null: false
    t.bigint "repo_id", null: false
    t.string "target_type", null: false
    t.datetime "updated_at", null: false
    t.index ["policy_id"], name: "idx_bpt_policy"
    t.index ["repo_id", "target_type", "normalized_pattern"], name: "idx_bpt_unique_repo_type_pattern", unique: true
    t.index ["repo_id", "target_type"], name: "idx_bpt_repo_type"
    t.index ["repo_id"], name: "index_branch_protection_targets_on_repo_id"
  end

  create_table "branches", id: :serial, comment: "Branches", force: :cascade do |t|
    t.integer "commit_author_id"
    t.string "commit_sha", limit: 40, null: false
    t.datetime "committed_date", precision: nil, null: false
    t.datetime "created_at", precision: nil, null: false
    t.datetime "deleted_at", precision: nil
    t.string "name", limit: 255, null: false
    t.string "protection_source", default: "none", null: false
    t.string "protection_state", default: "none", null: false
    t.string "remark"
    t.integer "repo_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["repo_id", "committed_date"], name: "idx_branches_repo_committed"
    t.index ["repo_id", "deleted_at"], name: "idx_branches_repo_deleted"
    t.index ["repo_id", "name", "commit_sha"], name: "branches_repo_id_name_commit_sha_uindex", unique: true
    t.index ["repo_id", "protection_source"], name: "idx_branches_repo_protection_source"
    t.index ["repo_id", "protection_state"], name: "idx_branches_repo_protection_state"
    t.index ["repo_id", "updated_at"], name: "idx_branches_repo_updated"
    t.index ["repo_id", "user_id"], name: "idx_branches_repo_user"
  end

  create_table "check_artifacts", force: :cascade do |t|
    t.bigint "run_id", null: false
    t.bigint "step_id"
    t.string "artifact_key", limit: 128, null: false
    t.datetime "expires_at"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_check_artifacts_on_expires_at"
    t.index ["run_id", "artifact_key"], name: "index_check_artifacts_on_run_id_and_artifact_key", unique: true
    t.index ["step_id"], name: "index_check_artifacts_on_step_id"
    t.check_constraint "artifact_key IS NULL OR btrim(artifact_key::text) <> ''::text", name: "ck_check_artifacts_artifact_key_not_blank"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_artifacts_detail_object"
  end

  create_table "check_finding_dismissals", force: :cascade do |t|
    t.bigint "repo_id", null: false
    t.string "source_key", limit: 128, null: false
    t.string "tool_key", limit: 128, null: false
    t.string "fingerprint", limit: 128, null: false
    t.bigint "user_id", null: false
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "idx_check_dismissal_expiry", where: "(revoked_at IS NULL)"
    t.index ["repo_id", "source_key", "tool_key", "fingerprint"], name: "uq_check_finding_active_dismissal", unique: true, where: "(revoked_at IS NULL)"
    t.index ["user_id"], name: "index_check_finding_dismissals_on_user_id"
    t.check_constraint "expires_at IS NULL OR expires_at > created_at", name: "ck_check_finding_dismissals_expiry"
    t.check_constraint "fingerprint IS NULL OR btrim(fingerprint::text) <> ''::text", name: "ck_check_finding_dismissals_fingerprint_not_blank"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_finding_dismissals_detail_object"
    t.check_constraint "revoked_at IS NULL OR revoked_at >= created_at", name: "ck_check_finding_dismissals_revocation"
    t.check_constraint "source_key IS NULL OR btrim(source_key::text) <> ''::text", name: "ck_check_finding_dismissals_source_key_not_blank"
    t.check_constraint "source_key::text ~ '^(cicd_integration|reporter):[1-9][0-9]*$'::text", name: "ck_check_finding_dismissals_source"
    t.check_constraint "tool_key IS NULL OR btrim(tool_key::text) <> ''::text", name: "ck_check_finding_dismissals_tool_key_not_blank"
  end

  create_table "check_findings", force: :cascade do |t|
    t.bigint "run_id", null: false
    t.bigint "report_id", null: false
    t.bigint "step_id"
    t.string "finding_key", limit: 128, null: false
    t.string "tool_key", limit: 128, null: false
    t.string "path", limit: 1024
    t.string "level", limit: 16, null: false
    t.string "severity", limit: 16
    t.string "fingerprint", limit: 128
    t.jsonb "detail", default: {}, null: false
    t.jsonb "provider_data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "run_id, md5((path)::text)", name: "idx_check_findings_run_path_hash"
    t.index ["report_id", "finding_key"], name: "index_check_findings_on_report_id_and_finding_key", unique: true
    t.index ["run_id", "severity"], name: "index_check_findings_on_run_id_and_severity"
    t.index ["run_id", "tool_key", "fingerprint"], name: "idx_check_findings_fingerprint"
    t.index ["step_id"], name: "index_check_findings_on_step_id"
    t.check_constraint "finding_key IS NULL OR btrim(finding_key::text) <> ''::text", name: "ck_check_findings_finding_key_not_blank"
    t.check_constraint "fingerprint IS NULL OR btrim(fingerprint::text) <> ''::text", name: "ck_check_findings_fingerprint_not_blank"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_findings_detail_object"
    t.check_constraint "jsonb_typeof(provider_data) = 'object'::text", name: "ck_check_findings_provider_data_object"
    t.check_constraint "level::text = ANY (ARRAY['notice'::character varying::text, 'warning'::character varying::text, 'failure'::character varying::text])", name: "ck_check_findings_level"
    t.check_constraint "path IS NULL OR btrim(path::text) <> ''::text", name: "ck_check_findings_path_not_blank"
    t.check_constraint "severity IS NULL OR (severity::text = ANY (ARRAY['info'::character varying::text, 'low'::character varying::text, 'medium'::character varying::text, 'high'::character varying::text, 'critical'::character varying::text]))", name: "ck_check_findings_severity"
    t.check_constraint "tool_key IS NULL OR btrim(tool_key::text) <> ''::text", name: "ck_check_findings_tool_key_not_blank"
  end

  create_table "check_metrics", force: :cascade do |t|
    t.bigint "run_id", null: false
    t.bigint "report_id", null: false
    t.string "key", limit: 128, null: false
    t.decimal "value", precision: 20, scale: 6, null: false
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["report_id"], name: "index_check_metrics_on_report_id"
    t.index ["run_id", "key"], name: "index_check_metrics_on_run_id_and_key", unique: true
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_metrics_detail_object"
    t.check_constraint "key IS NULL OR btrim(key::text) <> ''::text", name: "ck_check_metrics_key_not_blank"
    t.check_constraint "value <> ALL (ARRAY['NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric])", name: "ck_check_metrics_finite_value"
  end

  create_table "check_reports", force: :cascade do |t|
    t.bigint "run_id", null: false
    t.string "report_key", limit: 128, null: false
    t.string "format", limit: 32, null: false
    t.string "content_digest", limit: 64, null: false
    t.string "state", limit: 16, default: "pending", null: false
    t.datetime "imported_at"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "run_id"], name: "uq_check_report_run", unique: true
    t.index ["run_id", "report_key"], name: "index_check_reports_on_run_id_and_report_key", unique: true
    t.index ["state", "created_at"], name: "index_check_reports_on_state_and_created_at"
    t.check_constraint "content_digest IS NULL OR btrim(content_digest::text) <> ''::text", name: "ck_check_reports_content_digest_not_blank"
    t.check_constraint "content_digest::text ~ '^[0-9a-f]{64}$'::text", name: "ck_check_reports_digest"
    t.check_constraint "format::text = ANY (ARRAY['sarif'::character varying::text, 'junit'::character varying::text, 'codeclimate'::character varying::text, 'metrics'::character varying::text, 'annotations'::character varying::text])", name: "ck_check_reports_format"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_reports_detail_object"
    t.check_constraint "report_key IS NULL OR btrim(report_key::text) <> ''::text", name: "ck_check_reports_report_key_not_blank"
    t.check_constraint "state::text <> 'ready'::text OR imported_at IS NOT NULL", name: "ck_check_reports_ready_at"
    t.check_constraint "state::text = ANY (ARRAY['pending'::character varying::text, 'importing'::character varying::text, 'ready'::character varying::text, 'failed'::character varying::text])", name: "ck_check_reports_state"
  end

  create_table "check_runs", force: :cascade do |t|
    t.bigint "repo_id", null: false
    t.bigint "integration_id"
    t.bigint "integration_repo_id"
    t.bigint "pull_request_id"
    t.bigint "parent_run_id"
    t.bigint "triggered_by_id"
    t.string "source_key", limit: 128, null: false
    t.string "check_key", limit: 255, null: false
    t.string "name", limit: 255, null: false
    t.string "kind", limit: 16, null: false
    t.string "head_sha", limit: 64, null: false
    t.string "base_sha", limit: 64
    t.string "ref", limit: 255
    t.string "external_id", limit: 512
    t.integer "attempt", default: 1, null: false
    t.string "idempotency_key", limit: 128
    t.string "correlation_key", limit: 128
    t.datetime "execution_created_at", null: false
    t.datetime "provider_updated_at"
    t.string "status", limit: 16, null: false
    t.string "conclusion", limit: 16
    t.datetime "completed_at"
    t.string "reports_state", limit: 16, default: "pending", null: false
    t.jsonb "detail", default: {}, null: false
    t.jsonb "provider_data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "repo_id"], name: "uq_check_run_repo", unique: true
    t.index ["integration_id"], name: "index_check_runs_on_integration_id"
    t.index ["integration_repo_id"], name: "index_check_runs_on_integration_repo_id"
    t.index ["parent_run_id"], name: "index_check_runs_on_parent_run_id"
    t.index ["pull_request_id"], name: "index_check_runs_on_pull_request_id"
    t.index ["repo_id", "head_sha", "source_key", "check_key", "execution_created_at", "attempt", "id"], name: "idx_check_runs_latest_attempt"
    t.index ["repo_id", "ref", "execution_created_at"], name: "idx_check_runs_branch"
    t.index ["repo_id", "source_key", "correlation_key"], name: "uq_check_run_correlation_key", unique: true, where: "(correlation_key IS NOT NULL)"
    t.index ["repo_id", "source_key", "idempotency_key"], name: "uq_check_run_idempotency_key", unique: true, where: "(idempotency_key IS NOT NULL)"
    t.index ["repo_id", "source_key", "kind", "external_id", "attempt"], name: "uq_check_run_external_attempt", unique: true, where: "(external_id IS NOT NULL)"
    t.index ["triggered_by_id"], name: "index_check_runs_on_triggered_by_id"
    t.check_constraint "attempt >= 1", name: "ck_check_runs_attempt"
    t.check_constraint "base_sha IS NULL OR btrim(base_sha::text) <> ''::text", name: "ck_check_runs_base_sha_not_blank"
    t.check_constraint "check_key IS NULL OR btrim(check_key::text) <> ''::text", name: "ck_check_runs_check_key_not_blank"
    t.check_constraint "conclusion IS NULL OR (conclusion::text = ANY (ARRAY['success'::character varying::text, 'failure'::character varying::text, 'neutral'::character varying::text, 'warning'::character varying::text, 'cancelled'::character varying::text, 'skipped'::character varying::text, 'timed_out'::character varying::text, 'action_required'::character varying::text, 'error'::character varying::text]))", name: "ck_check_runs_conclusion"
    t.check_constraint "correlation_key IS NULL OR btrim(correlation_key::text) <> ''::text", name: "ck_check_runs_correlation_key_not_blank"
    t.check_constraint "external_id IS NOT NULL OR idempotency_key IS NOT NULL", name: "ck_check_runs_idempotent_identity"
    t.check_constraint "external_id IS NULL OR btrim(external_id::text) <> ''::text", name: "ck_check_runs_external_id_not_blank"
    t.check_constraint "external_id IS NULL OR octet_length(external_id::text) <= 1536", name: "ck_check_runs_external_id_bytes"
    t.check_constraint "head_sha IS NULL OR btrim(head_sha::text) <> ''::text", name: "ck_check_runs_head_sha_not_blank"
    t.check_constraint "idempotency_key IS NULL OR btrim(idempotency_key::text) <> ''::text", name: "ck_check_runs_idempotency_key_not_blank"
    t.check_constraint "integration_id IS NOT NULL AND source_key::text = ('cicd_integration:'::text || integration_id::text) OR integration_id IS NULL AND source_key::text ~ '^reporter:[1-9][0-9]*$'::text", name: "ck_check_runs_source"
    t.check_constraint "integration_repo_id IS NULL OR integration_id IS NOT NULL", name: "ck_check_runs_binding"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_runs_detail_object"
    t.check_constraint "jsonb_typeof(provider_data) = 'object'::text", name: "ck_check_runs_provider_data_object"
    t.check_constraint "kind::text = ANY (ARRAY['pipeline'::character varying::text, 'check'::character varying::text, 'status'::character varying::text, 'analysis'::character varying::text, 'review'::character varying::text])", name: "ck_check_runs_kind"
    t.check_constraint "name IS NULL OR btrim(name::text) <> ''::text", name: "ck_check_runs_name_not_blank"
    t.check_constraint "parent_run_id IS NULL OR parent_run_id <> id", name: "ck_check_runs_parent"
    t.check_constraint "reports_state::text = ANY (ARRAY['pending'::character varying::text, 'ready'::character varying::text, 'failed'::character varying::text])", name: "ck_check_runs_reports_state"
    t.check_constraint "source_key IS NULL OR btrim(source_key::text) <> ''::text", name: "ck_check_runs_source_key_not_blank"
    t.check_constraint "status::text <> 'completed'::text OR completed_at IS NOT NULL", name: "ck_check_runs_completed_at"
    t.check_constraint "status::text = 'completed'::text AND conclusion IS NOT NULL OR status::text <> 'completed'::text AND conclusion IS NULL", name: "ck_check_runs_conclusion_lifecycle"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'waiting'::character varying::text, 'in_progress'::character varying::text, 'completed'::character varying::text])", name: "ck_check_runs_status"
  end

  create_table "check_steps", force: :cascade do |t|
    t.bigint "run_id", null: false
    t.bigint "parent_id"
    t.integer "position", default: 0, null: false
    t.string "external_id", limit: 255
    t.integer "attempt", default: 1, null: false
    t.string "status", limit: 16, null: false
    t.string "conclusion", limit: 16
    t.datetime "provider_updated_at"
    t.jsonb "detail", default: {}, null: false
    t.jsonb "provider_data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "run_id"], name: "uq_check_step_run", unique: true
    t.index ["run_id", "external_id", "attempt"], name: "uq_check_step_attempt", unique: true, where: "(external_id IS NOT NULL)"
    t.index ["run_id", "parent_id", "position"], name: "index_check_steps_on_run_id_and_parent_id_and_position"
    t.check_constraint "\"position\" >= 0", name: "ck_check_steps_position"
    t.check_constraint "attempt >= 1", name: "ck_check_steps_attempt"
    t.check_constraint "conclusion IS NULL OR (conclusion::text = ANY (ARRAY['success'::character varying::text, 'failure'::character varying::text, 'neutral'::character varying::text, 'warning'::character varying::text, 'cancelled'::character varying::text, 'skipped'::character varying::text, 'timed_out'::character varying::text, 'action_required'::character varying::text, 'error'::character varying::text]))", name: "ck_check_steps_conclusion"
    t.check_constraint "external_id IS NULL OR btrim(external_id::text) <> ''::text", name: "ck_check_steps_external_id_not_blank"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_steps_detail_object"
    t.check_constraint "jsonb_typeof(provider_data) = 'object'::text", name: "ck_check_steps_provider_data_object"
    t.check_constraint "parent_id IS NULL OR parent_id <> id", name: "ck_check_steps_parent"
    t.check_constraint "status::text = 'completed'::text AND conclusion IS NOT NULL OR status::text <> 'completed'::text AND conclusion IS NULL", name: "ck_check_steps_conclusion_lifecycle"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'waiting'::character varying::text, 'in_progress'::character varying::text, 'completed'::character varying::text])", name: "ck_check_steps_status"
  end

  create_table "check_test_results", force: :cascade do |t|
    t.bigint "run_id", null: false
    t.bigint "report_id", null: false
    t.bigint "step_id"
    t.string "case_key", limit: 128, null: false
    t.string "result", limit: 16, null: false
    t.string "fingerprint", limit: 128
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["fingerprint"], name: "index_check_test_results_on_fingerprint"
    t.index ["report_id", "case_key"], name: "index_check_test_results_on_report_id_and_case_key", unique: true
    t.index ["run_id", "result"], name: "index_check_test_results_on_run_id_and_result"
    t.index ["step_id"], name: "index_check_test_results_on_step_id"
    t.check_constraint "case_key IS NULL OR btrim(case_key::text) <> ''::text", name: "ck_check_test_results_case_key_not_blank"
    t.check_constraint "fingerprint IS NULL OR btrim(fingerprint::text) <> ''::text", name: "ck_check_test_results_fingerprint_not_blank"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_check_test_results_detail_object"
    t.check_constraint "result::text = ANY (ARRAY['passed'::character varying::text, 'failed'::character varying::text, 'error'::character varying::text, 'skipped'::character varying::text])", name: "ck_check_test_results_result"
  end

  create_table "cicd_integration_events", force: :cascade do |t|
    t.bigint "integration_id", null: false
    t.bigint "repo_id"
    t.string "direction", limit: 8, null: false
    t.string "delivery_id", limit: 255
    t.string "state", limit: 16, default: "received", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "next_retry_at"
    t.datetime "processed_at"
    t.jsonb "request", default: {}, null: false
    t.jsonb "result", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["integration_id", "created_at"], name: "index_cicd_integration_events_on_integration_id_and_created_at"
    t.index ["integration_id", "direction", "delivery_id"], name: "uq_cicd_event_delivery", unique: true, where: "(delivery_id IS NOT NULL)"
    t.index ["repo_id"], name: "index_cicd_integration_events_on_repo_id"
    t.index ["state", "next_retry_at"], name: "idx_cicd_event_retry", where: "((state)::text = 'failed'::text)"
    t.check_constraint "attempts >= 0", name: "ck_cicd_integration_events_attempts"
    t.check_constraint "delivery_id IS NULL OR btrim(delivery_id::text) <> ''::text", name: "ck_cicd_integration_events_delivery_id_not_blank"
    t.check_constraint "direction::text = ANY (ARRAY['in'::character varying::text, 'out'::character varying::text])", name: "ck_cicd_integration_events_direction"
    t.check_constraint "jsonb_typeof(request) = 'object'::text", name: "ck_cicd_integration_events_request_object"
    t.check_constraint "jsonb_typeof(result) = 'object'::text", name: "ck_cicd_integration_events_result_object"
    t.check_constraint "state::text = ANY (ARRAY['received'::character varying::text, 'processing'::character varying::text, 'processed'::character varying::text, 'ignored'::character varying::text, 'failed'::character varying::text])", name: "ck_cicd_integration_events_state"
  end

  create_table "cicd_integration_repos", force: :cascade do |t|
    t.bigint "integration_id", null: false
    t.bigint "repo_id", null: false
    t.string "binding_key", limit: 128, default: "default", null: false
    t.string "external_project_id", limit: 255
    t.boolean "enabled", default: true, null: false
    t.jsonb "config", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "integration_id", "repo_id"], name: "uq_cicd_binding_identity", unique: true
    t.index ["integration_id", "external_project_id"], name: "uq_cicd_external_project", unique: true, where: "(external_project_id IS NOT NULL)"
    t.index ["integration_id", "repo_id", "binding_key"], name: "uq_cicd_repo_binding", unique: true
    t.index ["repo_id"], name: "index_cicd_integration_repos_on_repo_id"
    t.check_constraint "binding_key IS NULL OR btrim(binding_key::text) <> ''::text", name: "ck_cicd_integration_repos_binding_key_not_blank"
    t.check_constraint "external_project_id IS NULL OR btrim(external_project_id::text) <> ''::text", name: "ck_cicd_integration_repos_external_project_id_not_blank"
    t.check_constraint "jsonb_typeof(config) = 'object'::text", name: "ck_cicd_integration_repos_config_object"
  end

  create_table "cicd_integrations", force: :cascade do |t|
    t.string "provider", limit: 32, null: false
    t.string "name", limit: 255, null: false
    t.string "scope_type", limit: 16, null: false
    t.bigint "scope_id"
    t.string "inbound_token", limit: 64, null: false
    t.bigint "bot_user_id"
    t.boolean "enabled", default: true, null: false
    t.jsonb "config", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bot_user_id"], name: "index_cicd_integrations_on_bot_user_id"
    t.index ["inbound_token"], name: "index_cicd_integrations_on_inbound_token", unique: true
    t.index ["scope_type", "scope_id"], name: "index_cicd_integrations_on_scope_type_and_scope_id"
    t.check_constraint "inbound_token IS NULL OR btrim(inbound_token::text) <> ''::text", name: "ck_cicd_integrations_inbound_token_not_blank"
    t.check_constraint "jsonb_typeof(config) = 'object'::text", name: "ck_cicd_integrations_config_object"
    t.check_constraint "name IS NULL OR btrim(name::text) <> ''::text", name: "ck_cicd_integrations_name_not_blank"
    t.check_constraint "provider IS NULL OR btrim(provider::text) <> ''::text", name: "ck_cicd_integrations_provider_not_blank"
    t.check_constraint "scope_type::text = 'global'::text AND scope_id IS NULL OR (scope_type::text = ANY (ARRAY['team'::character varying::text, 'repo'::character varying::text])) AND scope_id IS NOT NULL AND scope_id > 0", name: "ck_cicd_integrations_scope"
    t.check_constraint "scope_type::text = ANY (ARRAY['global'::character varying::text, 'team'::character varying::text, 'repo'::character varying::text])", name: "ck_cicd_integrations_scope_type"
  end

  create_table "code_owner_duties", id: :serial, comment: "Code owner duty assignments", force: :cascade do |t|
    t.string "commit_id"
    t.string "file_path"
    t.string "line_num"
    t.integer "pr_reviewer_id"
    t.string "rule_regex"
    t.index ["pr_reviewer_id"], name: "idx_code_duty_pr_reviewer_id"
  end

  create_table "comments", id: :serial, comment: "Comments (target of the Note -> Comment rename)", force: :cascade do |t|
    t.integer "author_id"
    t.text "body"
    t.string "commit_id"
    t.datetime "created_at", null: false
    t.integer "diff_position_id"
    t.integer "level", default: 0
    t.bigint "parent_id"
    t.bigint "pr_review_id"
    t.integer "repo_id", default: 0
    t.bigint "root_id"
    t.bigint "target_id"
    t.string "target_type"
    t.datetime "updated_at", null: false
    t.integer "updated_by_id"
    t.index ["commit_id"], name: "idx_comments_commit_id"
    t.index ["diff_position_id"], name: "idx_comments_diff_position_id"
    t.index ["parent_id"], name: "idx_comments_parent_id"
    t.index ["pr_review_id"], name: "idx_comments_pr_review_id"
    t.index ["repo_id", "target_type"], name: "idx_comments_repo_type"
    t.index ["root_id"], name: "idx_comments_root_id"
    t.index ["target_id", "target_type", "updated_at"], name: "idx_comments_target_updated"
    t.index ["target_type"], name: "idx_comments_target_type"
  end

  create_table "contributions", id: :serial, comment: "User contribution records", force: :cascade do |t|
    t.text "contribution"
    t.integer "count", default: 0
    t.datetime "created_at", precision: nil
    t.string "date"
    t.date "date_time"
    t.datetime "updated_at", precision: nil
    t.integer "user_id", null: false
    t.index ["user_id", "created_at"], name: "idx_contributions_user_created"
    t.index ["user_id", "date_time", "count"], name: "idx_contributions_user_date_time_count"
  end

  create_table "deployment_environments", force: :cascade do |t|
    t.bigint "repo_id", null: false
    t.string "name", limit: 64, null: false
    t.bigint "current_deployment_id"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["current_deployment_id"], name: "uq_environment_current_deployment", unique: true, where: "(current_deployment_id IS NOT NULL)"
    t.index ["id", "repo_id"], name: "uq_deployment_environment_repo", unique: true
    t.index ["repo_id", "name"], name: "index_deployment_environments_on_repo_id_and_name", unique: true
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_deployment_environments_detail_object"
    t.check_constraint "name IS NULL OR btrim(name::text) <> ''::text", name: "ck_deployment_environments_name_not_blank"
  end

  create_table "deployment_pull_requests", force: :cascade do |t|
    t.bigint "deployment_id", null: false
    t.bigint "pull_request_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deployment_id", "pull_request_id"], name: "uq_deployment_pull_request", unique: true
    t.index ["pull_request_id"], name: "index_deployment_pull_requests_on_pull_request_id"
  end

  create_table "deployments", force: :cascade do |t|
    t.bigint "repo_id", null: false
    t.bigint "environment_id", null: false
    t.bigint "integration_id"
    t.string "source_key", limit: 128, null: false
    t.bigint "run_id"
    t.bigint "previous_deployment_id"
    t.bigint "deployed_by_id"
    t.string "sha", limit: 64, null: false
    t.string "external_id", limit: 512
    t.string "idempotency_key", limit: 128
    t.string "status", limit: 16, null: false
    t.datetime "deployed_at"
    t.datetime "finished_at"
    t.datetime "provider_updated_at"
    t.string "membership_state", limit: 16, default: "pending", null: false
    t.jsonb "detail", default: {}, null: false
    t.jsonb "provider_data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deployed_by_id"], name: "index_deployments_on_deployed_by_id"
    t.index ["environment_id", "deployed_at", "id"], name: "idx_deployments_environment_history"
    t.index ["id", "environment_id"], name: "uq_deployment_environment", unique: true
    t.index ["integration_id"], name: "index_deployments_on_integration_id"
    t.index ["previous_deployment_id"], name: "index_deployments_on_previous_deployment_id"
    t.index ["repo_id", "sha"], name: "index_deployments_on_repo_id_and_sha"
    t.index ["repo_id", "source_key", "external_id"], name: "uq_deployment_external_id", unique: true, where: "(external_id IS NOT NULL)"
    t.index ["repo_id", "source_key", "idempotency_key"], name: "uq_deployment_idempotency_key", unique: true, where: "(idempotency_key IS NOT NULL)"
    t.index ["run_id"], name: "index_deployments_on_run_id"
    t.check_constraint "(status::text <> ALL (ARRAY['failure'::character varying::text, 'cancelled'::character varying::text])) OR finished_at IS NOT NULL", name: "ck_deployments_finished_at"
    t.check_constraint "external_id IS NOT NULL OR idempotency_key IS NOT NULL", name: "ck_deployments_idempotent_identity"
    t.check_constraint "external_id IS NULL OR btrim(external_id::text) <> ''::text", name: "ck_deployments_external_id_not_blank"
    t.check_constraint "external_id IS NULL OR octet_length(external_id::text) <= 1536", name: "ck_deployments_external_id_bytes"
    t.check_constraint "idempotency_key IS NULL OR btrim(idempotency_key::text) <> ''::text", name: "ck_deployments_idempotency_key_not_blank"
    t.check_constraint "integration_id IS NOT NULL AND source_key::text = ('cicd_integration:'::text || integration_id::text) OR integration_id IS NULL AND source_key::text ~ '^reporter:[1-9][0-9]*$'::text", name: "ck_deployments_source"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_deployments_detail_object"
    t.check_constraint "jsonb_typeof(provider_data) = 'object'::text", name: "ck_deployments_provider_data_object"
    t.check_constraint "membership_state::text = ANY (ARRAY['pending'::character varying::text, 'ready'::character varying::text, 'failed'::character varying::text])", name: "ck_deployments_membership_state"
    t.check_constraint "previous_deployment_id IS NULL OR previous_deployment_id <> id", name: "ck_deployments_previous"
    t.check_constraint "sha IS NULL OR btrim(sha::text) <> ''::text", name: "ck_deployments_sha_not_blank"
    t.check_constraint "source_key IS NULL OR btrim(source_key::text) <> ''::text", name: "ck_deployments_source_key_not_blank"
    t.check_constraint "status::text <> 'success'::text OR deployed_at IS NOT NULL AND finished_at IS NOT NULL", name: "ck_deployments_success_at"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'in_progress'::character varying::text, 'success'::character varying::text, 'failure'::character varying::text, 'cancelled'::character varying::text])", name: "ck_deployments_status"
  end

  create_table "diff_positions", id: :serial, comment: "Diff position info for PR review comments", force: :cascade do |t|
    t.integer "author_id", null: false
    t.string "base_sha", limit: 40, null: false
    t.datetime "created_at", precision: nil
    t.text "diff_hunk"
    t.string "head_sha", limit: 40, null: false
    t.string "line_code", null: false
    t.integer "new_line"
    t.text "new_path", null: false
    t.integer "old_line"
    t.text "old_path", null: false
    t.text "original_backup", null: false
    t.integer "pull_request_id", null: false
    t.datetime "resolved_at", precision: nil
    t.boolean "resolved_state", default: false, null: false
    t.integer "resolved_user_id"
    t.string "start_line_code"
    t.integer "start_new_line"
    t.integer "start_old_line"
    t.string "start_sha", limit: 40, null: false
    t.datetime "updated_at", precision: nil
    t.index ["author_id"], name: "idx_diff_pos_author"
    t.index ["pull_request_id"], name: "idx_diff_pos_pr"
  end

  create_table "emails", id: :serial, comment: "User email addresses", force: :cascade do |t|
    t.integer "bits", default: 0, null: false
    t.datetime "confirmation_sent_at", precision: nil
    t.string "confirmation_token"
    t.datetime "confirmed_at", precision: nil
    t.datetime "created_at", precision: nil
    t.string "email", null: false
    t.string "state", default: "pending", null: false
    t.datetime "updated_at", precision: nil
    t.integer "user_id", null: false
    t.index ["confirmation_token"], name: "uq_emails_confirmation_token", unique: true
    t.index ["email", "state"], name: "idx_emails_email_state"
    t.index ["user_id"], name: "idx_emails_user"
    t.index ["user_id"], name: "uq_emails_user_commit", unique: true, where: "(((bits & 2) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
    t.index ["user_id"], name: "uq_emails_user_notification", unique: true, where: "(((bits & 8) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
    t.index ["user_id"], name: "uq_emails_user_primary", unique: true, where: "(((bits & 1) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
    t.index ["user_id"], name: "uq_emails_user_security", unique: true, where: "(((bits & 4) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
  end

  create_table "event_data", id: :serial, comment: "Activity event data", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.text "data"
    t.integer "event_id"
    t.datetime "updated_at", precision: nil
    t.index ["event_id"], name: "idx_event_data_event_id"
  end

  create_table "events", id: :serial, comment: "Activity events", force: :cascade do |t|
    t.integer "action"
    t.integer "author_id"
    t.datetime "created_at", precision: nil
    t.boolean "public", default: true
    t.integer "repo_id", default: 0
    t.integer "target_id"
    t.string "target_type"
    t.integer "team_id", default: 0
    t.string "title"
    t.datetime "updated_at", precision: nil
    t.index ["author_id", "created_at", "public"], name: "idx_events_author_created_public"
    t.index ["author_id", "public", "created_at"], name: "idx_events_author_public_created"
    t.index ["created_at"], name: "idx_events_created"
    t.index ["repo_id", "created_at", "action"], name: "idx_events_repo_created_action"
    t.index ["repo_id", "public"], name: "idx_events_repo_public"
    t.index ["target_id", "target_type"], name: "idx_events_tid_ttype"
    t.index ["team_id", "created_at"], name: "idx_events_team_created"
  end

  create_table "gpg_key_subkeys", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.text "fingerprint"
    t.integer "gpg_key_id"
    t.text "keyid"
    t.datetime "updated_at", precision: nil
    t.index ["fingerprint"], name: "uq_gpg_subkey_fingerprint", unique: true
    t.index ["gpg_key_id"], name: "idx_gpg_subkey_key"
    t.index ["keyid"], name: "uq_gpg_subkey_keyid", unique: true
  end

  create_table "gpg_keys", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.text "fingerprint"
    t.text "key"
    t.text "primary_keyid"
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["fingerprint"], name: "uq_gpg_keys_fingerprint", unique: true
    t.index ["primary_keyid"], name: "uq_gpg_keys_primary_keyid", unique: true
    t.index ["user_id"], name: "idx_gpg_keys_user"
  end

  create_table "gpg_signatures", id: :serial, force: :cascade do |t|
    t.text "commit_sha"
    t.datetime "created_at", precision: nil
    t.integer "gpg_key_id"
    t.text "gpg_key_primary_keyid"
    t.integer "gpg_key_subkey_id"
    t.text "gpg_key_user_email"
    t.text "gpg_key_user_name"
    t.integer "repo_id"
    t.string "type", limit: 30, default: "GpgSignatures::Commit", null: false
    t.datetime "updated_at", precision: nil
    t.integer "verification_status", default: 0, null: false
    t.index ["commit_sha"], name: "uq_gpg_sig_commit", unique: true
    t.index ["gpg_key_id"], name: "idx_gpg_sig_key"
    t.index ["gpg_key_primary_keyid"], name: "idx_gpg_sig_primary_key"
    t.index ["gpg_key_subkey_id"], name: "idx_gpg_sig_subkey"
    t.index ["repo_id"], name: "idx_gpg_sig_repo"
  end

  create_table "keys", id: :serial, comment: "SSH public keys", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.string "fingerprint"
    t.text "key"
    t.text "key_content"
    t.string "key_owner", default: ""
    t.string "key_salt"
    t.string "key_type"
    t.datetime "last_visited_at", precision: nil
    t.string "sha256_fingerprint"
    t.string "title", limit: 255
    t.string "type"
    t.datetime "updated_at", precision: nil
    t.integer "used_count", default: 0, null: false
    t.integer "user_id"
    t.index ["fingerprint"], name: "idx_keys_fingerprint"
    t.index ["key"], name: "idx_keys_key"
    t.index ["key_content"], name: "idx_keys_key_content"
    t.index ["sha256_fingerprint"], name: "uq_keys_sha256_fingerprint", unique: true
    t.index ["user_id"], name: "idx_keys_user"
  end

  create_table "label_pull_request_refs", id: :serial, comment: "Pull request - label mappings", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "label_id", null: false
    t.integer "pull_request_id", null: false
    t.datetime "updated_at", precision: nil
    t.index ["label_id"], name: "idx_label_pr_label_id"
    t.index ["pull_request_id", "label_id"], name: "uq_label_pr_pr_label_id", unique: true
  end

  create_table "label_ticket_refs", id: :serial, comment: "Issue - label mappings", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "label_id", null: false
    t.integer "ticket_id", null: false
    t.datetime "updated_at", precision: nil
  end

  create_table "labels", id: :serial, comment: "Labels", force: :cascade do |t|
    t.string "color", null: false
    t.datetime "created_at", precision: nil
    t.string "description"
    t.string "name", null: false
    t.integer "repo_id", default: 0, null: false
    t.integer "serial", default: 0
    t.integer "team_id", default: 0, null: false
    t.datetime "updated_at", precision: nil
    t.index ["repo_id", "description"], name: "idx_labels_repo_description"
    t.index ["repo_id", "name"], name: "idx_labels_repo_name"
    t.index ["team_id", "description"], name: "idx_labels_team_description"
    t.index ["team_id", "name"], name: "idx_labels_team_name"
  end

  create_table "namespace_path_histories", id: :serial, force: :cascade do |t|
    t.datetime "applied_time", precision: nil, null: false
    t.datetime "created_at", precision: nil, null: false
    t.boolean "deleted", default: false, null: false
    t.boolean "disabled", default: false, null: false
    t.integer "namespace_id", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "used_path", default: "", null: false
    t.index ["namespace_id", "applied_time"], name: "idx_nph_on_space_id_and_time"
    t.index ["used_path", "applied_time"], name: "idx_nph_on_used_path_and_time"
    t.index ["used_path", "namespace_id"], name: "uq_nph_on_used_path_and_namespace_id", unique: true
  end

  create_table "namespaces", id: :serial, comment: "Namespaces", force: :cascade do |t|
    t.string "address"
    t.string "complete_name"
    t.string "complete_path"
    t.datetime "created_at", precision: nil
    t.bigint "entity_id"
    t.string "initial_branch", default: "master"
    t.string "kind", default: "user", null: false
    t.string "name"
    t.integer "owner_id", null: false
    t.integer "parent_id", default: 0, null: false
    t.string "path"
    t.datetime "updated_at", precision: nil
    t.index "lower((complete_path)::text)", name: "idx_namespaces_complete_path_ci", unique: true
    t.index ["complete_path"], name: "uq_namespaces_complete_path", unique: true
    t.index ["kind", "entity_id"], name: "index_namespaces_on_kind_and_entity_id", unique: true
    t.index ["kind"], name: "index_namespaces_on_kind"
    t.index ["name"], name: "idx_namespaces_name"
    t.index ["parent_id", "updated_at"], name: "idx_namespaces_parent_updated"
    t.index ["parent_id"], name: "idx_namespaces_parent"
    t.index ["path"], name: "idx_namespaces_path"
  end

  create_table "notify_deliveries", force: :cascade do |t|
    t.integer "attempts_count", default: 0, null: false
    t.string "channel", null: false
    t.datetime "created_at", null: false
    t.datetime "delivered_at"
    t.string "idempotency_key", null: false
    t.boolean "inbox_direct", default: false, null: false
    t.boolean "inbox_mention", default: false, null: false
    t.boolean "inbox_muted", default: false, null: false
    t.boolean "inbox_read", default: false, null: false
    t.text "last_error"
    t.bigint "notify_event_id", null: false
    t.jsonb "payload", default: {}, null: false
    t.bigint "recipient_id"
    t.string "recipient_type"
    t.bigint "repo_id"
    t.datetime "scheduled_at"
    t.integer "status", default: 0, null: false
    t.bigint "target_id"
    t.string "target_type"
    t.datetime "updated_at", null: false
    t.index ["channel"], name: "idx_notify_delivery_channel"
    t.index ["idempotency_key"], name: "uq_notify_delivery_idempotency_key", unique: true
    t.index ["notify_event_id"], name: "idx_notify_delivery_event"
    t.index ["recipient_id", "inbox_mention", "inbox_read", "updated_at"], name: "idx_nd_inbox", where: "((channel)::text = 'database'::text)"
    t.index ["recipient_id", "repo_id", "inbox_read"], name: "idx_nd_repo", where: "((channel)::text = 'database'::text)"
    t.index ["recipient_type", "recipient_id"], name: "idx_notify_delivery_rcpt_type_rcpt"
    t.index ["scheduled_at"], name: "idx_notify_delivery_scheduled_at"
    t.index ["status"], name: "idx_notify_delivery_status"
    t.index ["target_type", "target_id"], name: "idx_notify_delivery_ttype_tid"
  end

  create_table "notify_events", force: :cascade do |t|
    t.bigint "actor_id"
    t.string "actor_type"
    t.datetime "created_at", null: false
    t.string "event_key", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "occurred_at", null: false
    t.bigint "repo_id"
    t.jsonb "snapshot"
    t.bigint "sprint_id"
    t.integer "status", default: 0, null: false
    t.string "subject_id"
    t.string "subject_type"
    t.bigint "team_id"
    t.datetime "updated_at", null: false
    t.index ["actor_type", "actor_id"], name: "idx_notify_event_actor_type_actor"
    t.index ["event_key"], name: "idx_notify_event_event_key"
    t.index ["occurred_at"], name: "idx_notify_event_occurred_at"
    t.index ["repo_id"], name: "idx_notify_event_repo"
    t.index ["subject_type", "subject_id"], name: "idx_notify_event_subj_type_subj"
    t.index ["team_id"], name: "idx_notify_event_team"
  end

  create_table "notify_integrations", force: :cascade do |t|
    t.jsonb "config", default: {}, null: false
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.boolean "enabled", default: true, null: false
    t.jsonb "encrypted_credentials", default: {}, null: false
    t.string "name", null: false
    t.string "provider", null: false
    t.bigint "team_id", null: false
    t.datetime "updated_at", null: false
    t.index ["team_id", "provider"], name: "idx_notify_integration_team_provider"
    t.index ["team_id"], name: "idx_notify_integration_team"
  end

  create_table "notify_logs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "error_message"
    t.integer "http_status"
    t.bigint "notify_delivery_id", null: false
    t.jsonb "request_headers", default: {}, null: false
    t.text "response_body"
    t.jsonb "response_headers", default: {}, null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["notify_delivery_id"], name: "idx_notify_logs_delivery"
    t.index ["status"], name: "idx_notify_logs_status"
  end

  create_table "notify_preferences", force: :cascade do |t|
    t.string "channel", null: false
    t.datetime "created_at", null: false
    t.boolean "enabled", default: true, null: false
    t.string "event_key", default: "*", null: false
    t.bigint "scope_id"
    t.string "scope_type", default: "global", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id", "scope_type", "scope_id", "event_key", "channel"], name: "idx_notify_preferences_unique", unique: true
    t.index ["user_id"], name: "idx_notify_pref_user"
  end

  create_table "notify_routes", force: :cascade do |t|
    t.jsonb "config", default: {}, null: false
    t.datetime "created_at", null: false
    t.boolean "enabled", default: true, null: false
    t.string "event_key", null: false
    t.bigint "notify_integration_id", null: false
    t.datetime "updated_at", null: false
    t.index ["notify_integration_id", "event_key"], name: "idx_notify_routes_unique", unique: true
    t.index ["notify_integration_id"], name: "idx_notify_routes_integration"
  end

  create_table "oauth_access_grants", id: :serial, comment: "OAuth access grants", force: :cascade do |t|
    t.integer "application_id", null: false
    t.string "code_challenge"
    t.string "code_challenge_method"
    t.datetime "created_at", precision: nil, null: false
    t.integer "expires_in", null: false
    t.text "redirect_uri", null: false
    t.string "resource"
    t.integer "resource_owner_id", null: false
    t.datetime "revoked_at", precision: nil
    t.string "scopes"
    t.string "token", null: false
    t.index ["application_id", "resource_owner_id"], name: "idx_oauth_grant_app_owner"
    t.index ["resource_owner_id"], name: "idx_owner_id"
    t.index ["token"], name: "uq_oauth_grant_token", unique: true
  end

  create_table "oauth_access_tokens", id: :serial, comment: "OAuth 2.0 access tokens", force: :cascade do |t|
    t.integer "application_id"
    t.integer "available_access"
    t.string "content", default: "", null: false
    t.datetime "created_at", precision: nil, null: false
    t.string "description"
    t.integer "expires_in"
    t.datetime "last_used_at"
    t.string "previous_refresh_token", default: "", null: false
    t.string "provider_account"
    t.string "refresh_token"
    t.string "resource"
    t.integer "resource_owner_id"
    t.datetime "revoked_at", precision: nil
    t.string "scopes"
    t.string "token", null: false
    t.datetime "updated_at", precision: nil
    t.index ["application_id", "resource_owner_id", "created_at"], name: "idx_oauth_token_app_owner_created"
    t.index ["application_id"], name: "idx_oauth_token_app"
    t.index ["provider_account"], name: "idx_oauth_token_provider_account"
    t.index ["refresh_token"], name: "uq_oauth_token_refresh_token", unique: true
    t.index ["resource_owner_id", "application_id"], name: "idx_oauth_token_owner_app"
    t.index ["token"], name: "uq_oauth_token_token", unique: true
  end

  create_table "oauth_applications", id: :serial, comment: "OAuth applications", force: :cascade do |t|
    t.integer "access_limit", default: 10000
    t.boolean "confidential", default: true, null: false
    t.datetime "created_at", precision: nil
    t.text "description", null: false
    t.boolean "dynamically_registered", default: false, null: false
    t.string "logo"
    t.string "name", null: false
    t.string "oauth_type", default: "User"
    t.string "provider_type"
    t.text "redirect_uri", null: false
    t.string "scopes", default: "", null: false
    t.string "secret", null: false
    t.string "site_url", null: false
    t.integer "team_id", default: 0
    t.string "uid", null: false
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["team_id", "uid"], name: "idx_oauth_app_team_uid"
    t.index ["uid"], name: "uq_oauth_app_uid", unique: true
  end

  create_table "operate_logs", id: :serial, comment: "Operation logs", force: :cascade do |t|
    t.integer "after_change_id"
    t.text "after_change_value"
    t.integer "before_change_id"
    t.text "before_change_value"
    t.string "change_type", limit: 60
    t.datetime "created_at", precision: nil
    t.jsonb "metadata"
    t.integer "operated_by_id"
    t.string "operated_by_type", limit: 60
    t.integer "state_type"
    t.integer "target_id"
    t.string "target_type", limit: 60
    t.integer "through_id"
    t.string "through_type", limit: 60
    t.text "through_value"
    t.integer "ticket_field_id"
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["metadata"], name: "idx_operate_logs_metadata", using: :gin
    t.index ["state_type"], name: "idx_operate_logs_state_type"
    t.index ["target_id", "target_type", "id"], name: "idx_operate_logs_tid_ttype_id"
    t.index ["ticket_field_id"], name: "idx_operate_logs_ticket_field_id"
    t.index ["user_id", "created_at"], name: "idx_operate_logs_user_id_created_at"
  end

  create_table "personal_access_tokens", comment: "Personal access tokens (API / git over HTTP)", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at"
    t.datetime "last_used_at"
    t.string "name", limit: 100, null: false
    t.datetime "revoked_at"
    t.text "scopes", default: [], null: false, array: true
    t.string "token_digest", limit: 64, null: false
    t.string "token_prefix", limit: 12, null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["token_digest"], name: "idx_pats_token_digest", unique: true
    t.index ["user_id", "name"], name: "idx_pats_user_name", unique: true
    t.index ["user_id"], name: "idx_pats_user"
  end

  create_table "phones", id: :serial, comment: "User phone numbers", force: :cascade do |t|
    t.string "captcha", limit: 20
    t.datetime "created_at", precision: nil
    t.datetime "expire_time", precision: nil
    t.string "from", limit: 20
    t.string "phone", limit: 20, null: false
    t.integer "state", default: 0
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["phone", "state"], name: "idx_phones_phone_state"
    t.index ["user_id"], name: "idx_phones_user"
  end

  create_table "pr_blocks", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "pull_request_id"
    t.integer "ref_pull_request_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["pull_request_id"], name: "idx_pr_blocks_pr"
    t.index ["ref_pull_request_id"], name: "idx_pr_blocks_ref_pull_request_id"
  end

  create_table "pr_conversations", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "pull_request_id", null: false
    t.integer "resource_object_id", null: false
    t.string "resource_object_type", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["pull_request_id", "id", "updated_at"], name: "pr_conversation_select_key"
    t.index ["resource_object_id", "resource_object_type"], name: "pr_conversation_resource_uniq_key", unique: true
  end

  create_table "pr_gate_overrides", force: :cascade do |t|
    t.bigint "pull_request_id", null: false
    t.bigint "user_id", null: false
    t.string "head_sha", limit: 64, null: false
    t.string "action", limit: 32, null: false
    t.string "context_digest", limit: 64, null: false
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.jsonb "detail", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_pr_gate_overrides_on_expires_at", where: "(revoked_at IS NULL)"
    t.index ["pull_request_id", "head_sha"], name: "index_pr_gate_overrides_on_pull_request_id_and_head_sha"
    t.index ["user_id"], name: "index_pr_gate_overrides_on_user_id"
    t.check_constraint "action::text <> 'mark_passed'::text OR expires_at IS NOT NULL", name: "ck_pr_gate_overrides_temporary_pass"
    t.check_constraint "action::text = ANY (ARRAY['bypass_merge'::character varying::text, 'mark_passed'::character varying::text])", name: "ck_pr_gate_overrides_action"
    t.check_constraint "context_digest IS NULL OR btrim(context_digest::text) <> ''::text", name: "ck_pr_gate_overrides_context_digest_not_blank"
    t.check_constraint "context_digest::text ~ '^[0-9a-f]{64}$'::text", name: "ck_pr_gate_overrides_digest"
    t.check_constraint "expires_at IS NULL OR expires_at > created_at", name: "ck_pr_gate_overrides_expiry"
    t.check_constraint "head_sha IS NULL OR btrim(head_sha::text) <> ''::text", name: "ck_pr_gate_overrides_head_sha_not_blank"
    t.check_constraint "jsonb_typeof(detail) = 'object'::text", name: "ck_pr_gate_overrides_detail_object"
    t.check_constraint "revoked_at IS NULL OR revoked_at >= created_at", name: "ck_pr_gate_overrides_revocation"
  end

  create_table "pr_infos", id: :serial, comment: "Pull request metadata", force: :cascade do |t|
    t.integer "additions"
    t.string "base_commit_sha"
    t.text "body"
    t.integer "commits_count"
    t.datetime "created_at", precision: nil
    t.integer "deletions"
    t.string "head_commit_sha"
    t.integer "pull_request_id"
    t.string "real_size"
    t.text "st_commits"
    t.text "st_diffs"
    t.string "start_commit_sha"
    t.string "state"
    t.datetime "updated_at", precision: nil
    t.text "viewed_diff_files"
    t.index ["head_commit_sha"], name: "idx_pr_infos_head_commit_sha"
    t.index ["pull_request_id"], name: "uq_pr_infos_pr", unique: true
  end

  create_table "pr_reviewers", id: :serial, comment: "Pull request reviewer and creator records", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "pull_request_id", null: false
    t.integer "repo_id", default: 0, null: false
    t.string "result", limit: 20, default: "pending", null: false
    t.string "role", limit: 20, null: false
    t.integer "score", default: 0, null: false
    t.datetime "updated_at", precision: nil
    t.integer "user_id", null: false
    t.index ["pull_request_id", "user_id", "role"], name: "uq_pr_reviewer_pr_user_role", unique: true
    t.index ["repo_id", "role"], name: "idx_pr_reviewer_repo_role"
    t.index ["user_id", "pull_request_id"], name: "idx_pr_reviewer_user_pr"
    t.index ["user_id", "role"], name: "idx_pr_reviewer_user_role"
  end

  create_table "pr_reviews", id: :serial, comment: "Pull request reviews", force: :cascade do |t|
    t.integer "author_id", null: false
    t.datetime "commit_date", precision: nil
    t.datetime "created_at", precision: nil, null: false
    t.integer "pull_request_id", null: false
    t.boolean "recheck", default: false
    t.integer "repo_id", null: false
    t.integer "root_comment_id", null: false
    t.string "state", default: "draft", null: false
    t.integer "team_id", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["author_id"], name: "idx_pr_reviews_author"
    t.index ["pull_request_id"], name: "idx_pr_reviews_pr"
    t.index ["repo_id"], name: "idx_pr_reviews_repo"
    t.index ["root_comment_id"], name: "idx_pr_reviews_comment_root_id"
  end

  create_table "pull_requests", id: :serial, comment: "Pull requests", force: :cascade do |t|
    t.integer "author_id"
    t.integer "bits", default: 8, null: false
    t.integer "check_state"
    t.datetime "closed_at", precision: nil
    t.integer "comment_count", default: 0
    t.datetime "created_at", precision: nil
    t.integer "iid"
    t.string "merge_commit_sha"
    t.string "merge_status"
    t.integer "repo_id", null: false
    t.integer "revert_id", default: 0, null: false
    t.string "source_branch", limit: 255, null: false
    t.string "state"
    t.integer "state_int"
    t.string "target_branch", limit: 255, null: false
    t.integer "team_id", default: 0, null: false
    t.string "title"
    t.datetime "updated_at", precision: nil
    t.integer "updated_by_id"
    t.index ["author_id", "updated_at"], name: "idx_pr_author_updated"
    t.index ["created_at"], name: "idx_pr_created"
    t.index ["repo_id", "author_id"], name: "idx_pr_repo_author"
    t.index ["repo_id", "created_at"], name: "idx_pr_repo_created"
    t.index ["repo_id", "iid"], name: "uq_pr_repo_iid", unique: true
    t.index ["repo_id", "merge_commit_sha", "state_int"], name: "idx_pr_repo_merge_commit_sha_state"
    t.index ["repo_id", "source_branch"], name: "idx_pr_repo_src_branch"
    t.index ["repo_id", "state", "source_branch"], name: "idx_pr_repo_state_src_branch"
    t.index ["repo_id", "state", "target_branch"], name: "idx_pr_repo_state_tgt_branch"
    t.index ["repo_id", "state_int", "closed_at"], name: "idx_pr_repo_state_closed_at"
    t.index ["repo_id", "state_int", "created_at"], name: "idx_pr_repo_state_created"
    t.index ["repo_id", "state_int", "target_branch", "id"], name: "idx_pr_repo_state_tgt_branch_id"
    t.index ["repo_id", "updated_at"], name: "idx_pr_repo_updated"
    t.index ["team_id", "repo_id"], name: "idx_pr_team_repo"
    t.index ["team_id", "source_branch"], name: "idx_pr_team_src_branch"
    t.index ["team_id", "state", "repo_id"], name: "idx_pr_team_state_repo"
    t.index ["team_id", "state_int", "created_at"], name: "idx_pr_team_state_created"
    t.index ["team_id", "target_branch"], name: "idx_pr_team_tgt_branch"
  end

  create_table "readonly_items", id: :serial, force: :cascade do |t|
    t.string "branch"
    t.datetime "created_at", precision: nil
    t.integer "creator_id"
    t.string "path"
    t.integer "repo_id"
    t.datetime "updated_at", precision: nil
    t.index ["repo_id", "branch", "path"], name: "idx_readonly_repo_branch_path"
  end

  create_table "releases", id: :serial, comment: "Releases", force: :cascade do |t|
    t.integer "author_id", null: false
    t.datetime "created_at", precision: nil
    t.text "description", null: false
    t.string "ref"
    t.string "release_type", default: "normal", null: false
    t.integer "repo_id", null: false
    t.string "tag_version", null: false
    t.integer "tar_gz_attach_file_id"
    t.string "title", null: false
    t.datetime "updated_at", precision: nil
    t.integer "zip_attach_file_id"
    t.index ["author_id"], name: "idx_releases_author"
    t.index ["repo_id"], name: "idx_releases_repo"
  end

  create_table "repo_contributions", id: :serial, force: :cascade do |t|
    t.float "code_percent", limit: 24, null: false
    t.float "code_rank", limit: 24, null: false
    t.float "composite_percent", limit: 24, null: false
    t.float "composite_rank", limit: 24, null: false
    t.datetime "created_at", precision: nil
    t.float "dev_percent", limit: 24, null: false
    t.float "dev_rank", limit: 24, null: false
    t.float "maintenance_percent", limit: 24, null: false
    t.float "maintenance_rank", limit: 24, null: false
    t.bigint "repo_id", null: false
    t.datetime "updated_at", precision: nil
    t.date "updated_date", null: false
    t.bigint "user_id", null: false
    t.index ["repo_id", "updated_date", "user_id"], name: "uq_repo_contrib_repo_updated_date_user", unique: true
    t.index ["repo_id", "user_id", "updated_date"], name: "idx_repo_contrib_repo_user_updated_date"
  end

  create_table "repo_key_refs", id: :serial, comment: "Deploy key - repository mappings", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "deploy_key_id", null: false
    t.boolean "enabled", default: true
    t.integer "repo_id", null: false
    t.datetime "updated_at", precision: nil
    t.index ["deploy_key_id", "enabled", "repo_id"], name: "idx_repo_key_refs_deploy_key_id_enabled_repo"
    t.index ["repo_id", "deploy_key_id"], name: "idx_repo_key_refs_repo_deploy_key_id"
  end

  create_table "repo_members", comment: "Repo-level members with explicit access level", force: :cascade do |t|
    t.integer "access_level", null: false
    t.datetime "created_at", null: false
    t.bigint "invited_by_id"
    t.bigint "repo_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["repo_id", "access_level"], name: "idx_repo_members_repo_access_level"
    t.index ["repo_id", "user_id"], name: "idx_repo_members_repo_user", unique: true
    t.index ["user_id"], name: "idx_repo_members_user"
  end

  create_table "repo_path_histories", id: :serial, force: :cascade do |t|
    t.datetime "applied_time", precision: nil, null: false
    t.string "belongs_namespace_path", default: "", null: false
    t.datetime "created_at", precision: nil, null: false
    t.boolean "deleted", default: false, null: false
    t.boolean "disabled", default: false, null: false
    t.integer "repo_id", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "used_path", default: "", null: false
    t.index ["belongs_namespace_path", "used_path", "repo_id"], name: "uq_rph_on_bnspath_and_upath_and_rid", unique: true
    t.index ["repo_id", "applied_time"], name: "idx_rph_on_repo_id_and_time"
    t.index ["used_path", "applied_time"], name: "idx_pph_on_upath_and_time"
  end

  create_table "repo_push_configs", id: :serial, force: :cascade do |t|
    t.string "author_email_suffix", default: ""
    t.string "commit_message_regex", limit: 1024, default: ""
    t.datetime "created_at", precision: nil
    t.boolean "except_manager", default: false
    t.integer "max_file_size", default: 0
    t.integer "repo_id"
    t.boolean "require_author_email_registered", default: false
    t.boolean "restrict_author_email_suffix", default: false
    t.boolean "restrict_branch", default: false
    t.boolean "restrict_commit_message", default: false
    t.boolean "restrict_file_size", default: false
    t.boolean "restrict_push_own_commit", default: false
    t.boolean "restrict_submission_username", default: false
    t.datetime "updated_at", precision: nil
    t.index ["repo_id"], name: "idx_repo_push_cfg_repo"
  end

  create_table "repos", id: :serial, comment: "Repositories", force: :cascade do |t|
    t.boolean "archived", default: false, null: false
    t.integer "bits", default: 827, null: false
    t.string "come_from"
    t.datetime "created_at", precision: nil
    t.integer "creator_id"
    t.string "default_branch"
    t.text "description"
    t.string "disk_path", limit: 540
    t.string "homepage"
    t.string "import_url", default: ""
    t.integer "lang_id", default: 0
    t.text "lang_stats"
    t.datetime "last_activity_at", precision: nil
    t.datetime "last_push_at", precision: nil
    t.integer "min_pr_reviewers", default: 1, null: false
    t.string "name"
    t.string "name_new"
    t.integer "namespace_id"
    t.string "path"
    t.string "path_new"
    t.string "pr_merge_option", default: "merge", null: false
    t.integer "repo_size", default: 0, null: false
    t.string "storages"
    t.integer "team_id", default: 0, null: false
    t.string "type", limit: 64
    t.datetime "updated_at", precision: nil
    t.string "visibility", limit: 16, default: "public", null: false
    t.integer "webhook_count", default: 0, null: false
    t.index "namespace_id, lower((path)::text)", name: "idx_repos_path_ns_ci"
    t.index ["bits"], name: "idx_repos_bits"
    t.index ["creator_id"], name: "idx_repos_creator"
    t.index ["disk_path"], name: "idx_repos_disk_path"
    t.index ["import_url"], name: "idx_repos_import_url"
    t.index ["namespace_id", "created_at"], name: "idx_repos_ns_created"
    t.index ["namespace_id", "name_new"], name: "uq_repos_ns_name_new", unique: true
    t.index ["namespace_id", "path_new"], name: "uq_repos_ns_path_new", unique: true
    t.index ["namespace_id"], name: "idx_repos_ns"
    t.index ["path", "namespace_id"], name: "uq_repos_path_ns", unique: true
    t.index ["team_id"], name: "idx_repos_team"
    t.index ["type"], name: "idx_repos_type"
  end

  create_table "sprints", id: :serial, force: :cascade do |t|
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.text "description"
    t.date "end_date"
    t.date "start_date"
    t.datetime "started_at"
    t.string "status", default: "planned", null: false
    t.integer "team_id", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["team_id", "start_date"], name: "index_sprints_on_team_id_and_start_date"
    t.index ["team_id", "status"], name: "index_sprints_on_team_id_and_status"
    t.index ["team_id", "title"], name: "index_sprints_on_team_id_and_title", unique: true
    t.index ["team_id"], name: "index_sprints_on_team_id"
    t.index ["team_id"], name: "index_sprints_one_active_per_team", unique: true, where: "((status)::text = 'active'::text)"
  end

  create_table "system_settings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", limit: 64, null: false
    t.datetime "updated_at", null: false
    t.jsonb "value", default: {}, null: false
    t.index ["key"], name: "index_system_settings_on_key", unique: true
  end

  create_table "team_members", id: :serial, comment: "Team members", force: :cascade do |t|
    t.boolean "active", default: true
    t.integer "auth_source", default: 0
    t.string "block_message"
    t.string "block_status"
    t.datetime "created_at", precision: nil
    t.datetime "expired_at", precision: nil
    t.integer "insert_type", default: 0, null: false
    t.text "intro"
    t.string "remark"
    t.integer "role_id", default: 0
    t.integer "team_id"
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["expired_at", "auth_source"], name: "idx_team_members_expired_at_auth_source"
    t.index ["team_id", "role_id"], name: "idx_team_members_team_role_id"
    t.index ["user_id"], name: "idx_team_members_user"
  end

  create_table "team_roles", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.text "description"
    t.string "ident", default: "custom_role"
    t.string "name"
    t.bigint "permissions_1", default: 0, null: false
    t.bigint "permissions_2", default: 0, null: false
    t.boolean "system_default", default: false
    t.integer "team_id"
    t.datetime "updated_at", precision: nil
    t.index ["ident"], name: "idx_team_roles_system_ident", unique: true, where: "(team_id IS NULL)"
    t.index ["team_id", "name"], name: "idx_team_roles_team_name"
  end

  create_table "team_templates", force: :cascade do |t|
    t.text "content", default: "", null: false
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.string "kind", null: false
    t.bigint "team_id", null: false
    t.bigint "ticket_type_id"
    t.datetime "updated_at", null: false
    t.bigint "updated_by_id"
    t.index ["team_id", "kind"], name: "idx_team_templates_kind", unique: true, where: "(ticket_type_id IS NULL)"
    t.index ["team_id", "ticket_type_id"], name: "idx_team_templates_ticket_type", unique: true, where: "(ticket_type_id IS NOT NULL)"
    t.index ["ticket_type_id"], name: "index_team_templates_on_ticket_type_id"
    t.check_constraint "(kind::text = 'ticket'::text) = (ticket_type_id IS NOT NULL)", name: "chk_team_templates_ticket_type"
  end

  create_table "teams", force: :cascade do |t|
    t.string "address"
    t.string "avatar"
    t.string "complete_name"
    t.string "complete_path", null: false
    t.datetime "created_at", precision: nil, null: false
    t.string "default_locale", limit: 10
    t.integer "default_role_id", default: 0
    t.string "description", default: ""
    t.datetime "last_event_date", precision: nil
    t.string "message_content"
    t.string "name", null: false
    t.string "oauth_scopes"
    t.integer "owner_id", null: false
    t.string "path", null: false
    t.bigint "ticket_priority_set_id", null: false
    t.bigint "ticket_state_set_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "webhooks_count", default: 50
    t.index ["complete_path"], name: "index_teams_on_complete_path", unique: true
    t.index ["owner_id"], name: "index_teams_on_owner_id"
    t.index ["path"], name: "index_teams_on_path", unique: true
    t.index ["ticket_priority_set_id"], name: "index_teams_on_ticket_priority_set_id"
    t.index ["ticket_state_set_id"], name: "index_teams_on_ticket_state_set_id"
  end

  create_table "ticket_collaborators", id: :serial, comment: "Issue collaborators", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "ticket_id", null: false
    t.datetime "updated_at", precision: nil
    t.integer "user_id", null: false
    t.index ["ticket_id", "user_id"], name: "uq_ticket_collab_ticket_user", unique: true
    t.index ["user_id"], name: "idx_ticket_collab_user"
  end

  create_table "ticket_collections", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "ticket_id", default: 0
    t.datetime "updated_at", precision: nil
    t.integer "user_id", default: 0
    t.index ["ticket_id", "user_id"], name: "uq_ticket_collect_ticket_user", unique: true
    t.index ["user_id"], name: "idx_ticket_collect_user"
  end

  create_table "ticket_field_values", comment: "Ticket custom field values", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "field_id", null: false
    t.integer "ticket_id", null: false
    t.datetime "updated_at", null: false
    t.boolean "value_bool"
    t.datetime "value_dt"
    t.integer "value_int"
    t.bigint "value_ints", default: [], array: true
    t.decimal "value_num"
    t.text "value_text"
    t.index ["field_id", "value_bool", "ticket_id"], name: "idx_fv_field_bool_ticket"
    t.index ["field_id", "value_dt", "ticket_id"], name: "idx_fv_field_dt_ticket"
    t.index ["field_id", "value_dt"], name: "idx_fv_dt"
    t.index ["field_id", "value_int", "ticket_id"], name: "idx_fv_field_int_ticket"
    t.index ["field_id", "value_int"], name: "idx_fv_int"
    t.index ["field_id", "value_num", "ticket_id"], name: "idx_fv_field_num_ticket"
    t.index ["field_id", "value_num"], name: "idx_fv_num"
    t.index ["ticket_id", "field_id"], name: "idx_fv_unique", unique: true
    t.index ["ticket_id"], name: "idx_fv_ticket"
    t.index ["value_ints"], name: "idx_fv_ints", using: :gin
  end

  create_table "ticket_fields", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "default_value"
    t.integer "display_width", default: 120
    t.string "field_key", limit: 64
    t.boolean "is_hidden", default: false
    t.boolean "is_required", default: false
    t.boolean "is_system", default: false
    t.string "name"
    t.string "name_i18n_key", limit: 128
    t.text "options"
    t.string "placeholder"
    t.boolean "searchable", default: false, null: false
    t.integer "sort", default: 0
    t.boolean "sortable", default: false, null: false
    t.bigint "ticket_field_set_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "value_type", limit: 32, default: "text", null: false
    t.index ["field_key", "ticket_field_set_id"], name: "idx_fields_key_field_set"
    t.index ["ticket_field_set_id", "field_key"], name: "idx_fields_set_key", unique: true, where: "(field_key IS NOT NULL)"
    t.index ["ticket_field_set_id"], name: "idx_fields_field_set"
  end

  create_table "ticket_links", force: :cascade do |t|
    t.integer "author_id"
    t.datetime "created_at", precision: nil, null: false
    t.string "ref_type", default: "normal", null: false
    t.string "source_type", default: "Ticket", null: false
    t.integer "target_id", null: false
    t.integer "ticket_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["target_id"], name: "idx_ticket_links_tid"
    t.index ["ticket_id", "target_id", "source_type"], name: "uq_ticket_links_ticket_tid_source_type", unique: true
    t.index ["ticket_id"], name: "idx_ticket_links_ticket"
  end

  create_table "ticket_priorities", force: :cascade do |t|
    t.string "color", limit: 16, default: "#8C92A4", null: false
    t.datetime "created_at", null: false
    t.boolean "is_system", default: false, null: false
    t.integer "level", null: false
    t.string "name", limit: 64
    t.string "name_i18n_key", limit: 128
    t.integer "serial"
    t.bigint "ticket_priority_set_id", null: false
    t.datetime "updated_at", null: false
    t.index ["ticket_priority_set_id", "level"], name: "idx_tp_set_level", unique: true
    t.index ["ticket_priority_set_id"], name: "index_ticket_priorities_on_ticket_priority_set_id"
  end

  create_table "ticket_priority_sets", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "is_system", default: false, null: false
    t.string "name"
    t.string "name_i18n_key", limit: 128
    t.integer "team_id"
    t.datetime "updated_at", null: false
    t.index ["name_i18n_key"], name: "idx_tps_system_i18n_key", unique: true, where: "(team_id IS NULL)"
    t.index ["team_id", "name"], name: "idx_tps_team_name", unique: true, where: "(team_id IS NOT NULL)"
    t.index ["team_id"], name: "idx_tps_team"
  end

  create_table "ticket_state_sets", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "enabled", default: true, null: false
    t.boolean "is_system", default: false, null: false
    t.string "name", limit: 64
    t.string "name_i18n_key", limit: 128
    t.integer "team_id"
    t.datetime "updated_at", null: false
    t.index ["name_i18n_key"], name: "idx_state_sets_system_key", unique: true, where: "(team_id IS NULL)"
    t.index ["team_id", "name"], name: "idx_state_sets_team_name", unique: true, where: "(team_id IS NOT NULL)"
    t.index ["team_id", "name_i18n_key"], name: "idx_state_sets_team_i18n_key", unique: true, where: "(team_id IS NOT NULL)"
    t.index ["team_id"], name: "idx_state_sets_team_id"
  end

  create_table "ticket_states", force: :cascade do |t|
    t.string "color", limit: 16, default: "#8C92A4", null: false
    t.datetime "created_at", null: false
    t.string "icon", limit: 64, default: "state-open", null: false
    t.boolean "is_system", default: false, null: false
    t.string "phase", limit: 32, default: "open", null: false
    t.integer "serial"
    t.boolean "state_to_any", default: true, null: false
    t.bigint "ticket_state_set_id", null: false
    t.string "title", limit: 64
    t.string "title_i18n_key", limit: 128
    t.datetime "updated_at", null: false
    t.index ["ticket_state_set_id"], name: "idx_ticket_states_state_set"
  end

  create_table "ticket_types", force: :cascade do |t|
    t.string "color", limit: 16, default: "#8C92A4", null: false
    t.datetime "created_at", null: false
    t.string "icon", limit: 64
    t.string "ident_prefix", limit: 1
    t.boolean "is_system", default: false, null: false
    t.string "name", limit: 64
    t.string "name_i18n_key", limit: 128
    t.integer "serial"
    t.integer "team_id"
    t.bigint "ticket_priority_set_id", null: false
    t.bigint "ticket_state_set_id", null: false
    t.string "type_name", limit: 64, null: false
    t.datetime "updated_at", null: false
    t.boolean "visible", default: true, null: false
    t.index ["ident_prefix"], name: "idx_ticket_types_system_ident_prefix", unique: true, where: "((team_id IS NULL) AND (ident_prefix IS NOT NULL))"
    t.index ["name_i18n_key"], name: "idx_field_sets_system_key", unique: true, where: "(team_id IS NULL)"
    t.index ["team_id", "ident_prefix"], name: "idx_ticket_types_team_ident_prefix", unique: true, where: "((team_id IS NOT NULL) AND (ident_prefix IS NOT NULL))"
    t.index ["team_id", "name"], name: "idx_field_sets_team_name", unique: true, where: "(team_id IS NOT NULL)"
    t.index ["team_id", "type_name"], name: "idx_field_sets_team_ticket_type", unique: true, where: "(team_id IS NOT NULL)"
    t.index ["team_id"], name: "idx_field_sets_team_id"
    t.index ["ticket_priority_set_id"], name: "idx_field_sets_priority_set"
    t.index ["ticket_state_set_id"], name: "idx_field_sets_state_set"
    t.index ["type_name"], name: "idx_field_sets_system_ticket_type", unique: true, where: "(team_id IS NULL)"
  end

  create_table "ticket_view_conditions", force: :cascade do |t|
    t.string "comparator"
    t.datetime "created_at", null: false
    t.integer "field_id", default: 0
    t.string "field_type", default: ""
    t.string "logic", default: "and", null: false
    t.string "property", null: false
    t.integer "ticket_view_id", null: false
    t.datetime "updated_at", null: false
    t.string "value"
    t.index ["ticket_view_id", "property", "comparator", "value", "field_id"], name: "idx_tvc_uniqueness", unique: true
    t.index ["ticket_view_id"], name: "idx_ticket_view_cond_view"
  end

  create_table "ticket_view_settings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "hidden", default: false, null: false
    t.integer "sort", default: 0, null: false
    t.integer "team_id", null: false
    t.integer "ticket_view_id", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["ticket_view_id"], name: "idx_ticket_view_setting_view"
    t.index ["user_id", "team_id"], name: "idx_ticket_view_setting_user_team"
  end

  create_table "ticket_views", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "creator_id", null: false
    t.integer "custom_field_id", default: 0
    t.string "display_type"
    t.string "mode"
    t.string "sort_direction"
    t.string "sort_field"
    t.integer "team_id", null: false
    t.string "title", null: false
    t.integer "type_category", default: 0, null: false
    t.datetime "updated_at", null: false
    t.string "visibility", default: "private", null: false
    t.index ["creator_id"], name: "idx_ticket_views_creator"
    t.index ["team_id", "type_category", "visibility"], name: "idx_ticket_views_team_cat_visibility"
  end

  create_table "tickets", id: :serial, comment: "Issues", force: :cascade do |t|
    t.integer "assignee_id", default: 0
    t.integer "author_id"
    t.integer "comment_count", default: 0
    t.datetime "created_at", precision: nil
    t.datetime "deleted_at"
    t.integer "depth", default: 0, null: false
    t.bigint "field_set_id", null: false
    t.string "ident", limit: 60
    t.integer "iid"
    t.integer "parent_id", default: 0
    t.integer "priority_id", default: 0
    t.integer "repo_id", default: 0
    t.integer "root_id", default: 0, null: false
    t.integer "sort", default: 0, null: false
    t.string "source", limit: 32
    t.integer "sprint_id"
    t.integer "state_id", default: 1
    t.integer "team_id", default: 0, null: false
    t.datetime "updated_at", precision: nil
    t.integer "updated_by_id"
    t.index ["assignee_id"], name: "idx_tickets_assignee"
    t.index ["author_id", "updated_at"], name: "idx_tickets_author_updated"
    t.index ["created_at"], name: "idx_tickets_created"
    t.index ["deleted_at"], name: "idx_tickets_deleted"
    t.index ["field_set_id"], name: "idx_tickets_field_set"
    t.index ["ident"], name: "idx_tickets_ident"
    t.index ["parent_id"], name: "idx_tickets_parent"
    t.index ["repo_id", "created_at"], name: "idx_tickets_repo_created"
    t.index ["repo_id", "iid"], name: "idx_tickets_repo_iid"
    t.index ["repo_id", "state_id", "priority_id", "created_at"], name: "idx_tickets_repo_state_id_priority_id_created"
    t.index ["root_id", "sort"], name: "idx_tickets_root_id_sort"
    t.index ["source"], name: "idx_tickets_source"
    t.index ["sprint_id"], name: "index_tickets_on_sprint_id"
    t.index ["team_id", "created_at"], name: "idx_tickets_team_created"
    t.index ["team_id", "deleted_at"], name: "idx_tickets_team_deleted"
    t.index ["team_id", "id", "created_at"], name: "idx_tickets_team_id_created"
    t.index ["team_id", "repo_id", "created_at"], name: "idx_tickets_team_repo_created"
    t.index ["team_id", "sprint_id"], name: "index_tickets_on_team_id_and_sprint_id"
    t.index ["team_id", "state_id", "priority_id", "created_at"], name: "idx_tickets_team_state_id_priority_id_created"
    t.index ["team_id", "state_id", "repo_id", "created_at"], name: "idx_tickets_team_state_id_repo_created"
  end

  create_table "user_pinned_repos", id: :serial, comment: "Pinned repositories for users", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "order", null: false
    t.integer "repo_id", null: false
    t.datetime "updated_at", precision: nil
    t.integer "user_id", null: false
    t.index ["repo_id", "user_id"], name: "uq_user_pin_repo_repo_user", unique: true
    t.index ["user_id", "order"], name: "idx_user_pin_repo_user_order"
  end

  create_table "users", id: :serial, comment: "Users", force: :cascade do |t|
    t.boolean "admin", default: false, null: false
    t.string "avatar"
    t.datetime "confirmation_sent_at", precision: nil
    t.string "confirmation_token", limit: 64
    t.datetime "confirmed_at", precision: nil
    t.datetime "created_at", precision: nil
    t.string "email"
    t.string "encrypted_password", limit: 80
    t.integer "failed_attempts", default: 0
    t.datetime "locked_at", precision: nil
    t.string "motto", default: "Hi, every one!", null: false
    t.string "name"
    t.boolean "need_change_password", default: false, null: false
    t.datetime "remember_created_at", precision: nil
    t.datetime "reset_password_sent_at", precision: nil
    t.string "reset_password_token", limit: 64
    t.integer "role", default: 0
    t.integer "sign_in_count", default: 0
    t.string "state", limit: 20
    t.datetime "updated_at", precision: nil
    t.string "username"
    t.index ["admin"], name: "idx_users_admin"
    t.index ["confirmation_token"], name: "uq_users_confirmation_token", unique: true
    t.index ["email"], name: "uq_users_email", unique: true
    t.index ["name"], name: "idx_users_name"
    t.index ["reset_password_token"], name: "uq_users_reset_password_token", unique: true
    t.index ["username"], name: "idx_users_username"
  end

  create_table "web_hooks", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.jsonb "auth_config", default: {}, null: false
    t.string "auth_header", limit: 128
    t.text "auth_secret"
    t.string "auth_type", limit: 32, default: "none", null: false
    t.integer "consecutive_failures", default: 0, null: false
    t.datetime "created_at", null: false
    t.integer "creator_id"
    t.text "custom_headers"
    t.text "description"
    t.datetime "disabled_at"
    t.jsonb "event_filter", default: {}, null: false
    t.text "event_keys", default: [], null: false, array: true
    t.string "hook_type", limit: 16, default: "system", null: false
    t.integer "repo_id"
    t.integer "team_id", null: false
    t.string "title", limit: 128
    t.datetime "updated_at", null: false
    t.text "url", null: false
    t.index ["creator_id"], name: "idx_web_hooks_creator"
    t.index ["event_keys"], name: "idx_web_hooks_event_keys", using: :gin
    t.index ["hook_type"], name: "idx_web_hooks_hook_type"
    t.index ["repo_id"], name: "idx_web_hooks_repo"
    t.index ["team_id"], name: "idx_web_hooks_team"
  end

  create_table "wiki_entries", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "creator_id", default: 0
    t.datetime "deleted_at", precision: nil
    t.string "entry_type", null: false, comment: "polymorphic type: 'WikiSpace' | 'Folder' | 'AttachFile'"
    t.boolean "is_top", default: false
    t.string "name", null: false
    t.integer "parent_id", default: 0, null: false
    t.string "password"
    t.integer "public", default: 0
    t.integer "repo_id", default: 0
    t.integer "sort", default: 0
    t.integer "status", default: 0
    t.integer "target_id", default: 0, null: false, comment: "polymorphic FK to entry_type record"
    t.integer "team_id", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["entry_type", "target_id"], name: "idx_wiki_entry_entry_type_tid"
    t.index ["team_id", "entry_type", "target_id"], name: "idx_wiki_entry_team_entry_type_tid"
  end

  create_table "wiki_entry_permissions", force: :cascade do |t|
    t.string "access_level", default: "none"
    t.datetime "created_at", precision: nil, null: false
    t.integer "entry_id", null: false, comment: "FK -> wiki_entries"
    t.integer "target_id"
    t.string "target_type"
    t.integer "team_id", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["entry_id", "target_type", "target_id"], name: "idx_wiki_perm_entry_id_ttype_tid"
    t.index ["target_type", "target_id"], name: "idx_wiki_perm_ttype_tid"
    t.index ["team_id", "entry_id"], name: "idx_wiki_perm_team_entry_id"
  end

  create_table "wiki_entry_ticket_refs", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "entry_id", null: false, comment: "FK -> wiki_entries"
    t.integer "team_id", null: false
    t.integer "ticket_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["entry_id"], name: "idx_wiki_entry_ticket_entry_id"
    t.index ["ticket_id", "entry_id"], name: "uq_wiki_entry_ticket_ticket_entry_id", unique: true
  end

  create_table "wiki_nodes", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "creator_id", default: 0
    t.integer "editor_id", default: 0
    t.string "extname", default: ""
    t.string "git_path", limit: 1024, default: "", null: false, comment: "Full path inside wiki repo e.g. 'Home' or 'docs/api-guide/Intro'"
    t.datetime "last_updated_at", precision: nil
    t.string "name", limit: 1024, null: false
    t.string "node_type", default: "unknown", null: false
    t.integer "parent_id", default: 0, null: false
    t.integer "sort_order", default: 0, comment: "display order"
    t.integer "space_id", null: false, comment: "FK -> wiki_spaces"
    t.integer "team_id", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["git_path"], name: "idx_wiki_nodes_git_path"
    t.index ["space_id", "parent_id"], name: "idx_wiki_nodes_space_id_parent"
    t.index ["space_id"], name: "idx_wiki_nodes_space_id"
  end

  create_table "wiki_spaces", force: :cascade do |t|
    t.integer "category_id", default: 0, comment: "wiki subgroup / category"
    t.datetime "created_at", precision: nil, null: false
    t.integer "creator_id"
    t.text "description"
    t.datetime "last_updated_at", precision: nil
    t.string "name", null: false
    t.string "path", null: false
    t.integer "repo_id", null: false
    t.string "space_path", default: "", null: false, comment: "Directory prefix inside wiki repo. '' for repo wiki, 'docs/{path}' for team KB"
    t.integer "team_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["repo_id"], name: "idx_wiki_spaces_repo"
    t.index ["team_id", "path", "repo_id"], name: "uq_wiki_spaces_team_path_repo", unique: true
    t.index ["team_id"], name: "idx_wiki_spaces_team"
  end

  add_foreign_key "branch_protection_exceptions", "branch_protection_policies", column: "policy_id"
  add_foreign_key "branch_protection_exceptions", "repos"
  add_foreign_key "branch_protection_policies", "repos"
  add_foreign_key "branch_protection_policies", "users", column: "created_by_id"
  add_foreign_key "branch_protection_policy_members", "branch_protection_policies", column: "policy_id"
  add_foreign_key "branch_protection_policy_members", "repos"
  add_foreign_key "branch_protection_policy_members", "users"
  add_foreign_key "branch_protection_targets", "branch_protection_policies", column: "policy_id"
  add_foreign_key "branch_protection_targets", "repos"
  add_foreign_key "check_artifacts", "check_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "check_artifacts", "check_steps", column: ["step_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_artifacts_step"
  add_foreign_key "check_finding_dismissals", "repos"
  add_foreign_key "check_finding_dismissals", "users"
  add_foreign_key "check_findings", "check_reports", column: ["report_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_findings_report", on_delete: :cascade
  add_foreign_key "check_findings", "check_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "check_findings", "check_steps", column: ["step_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_findings_step"
  add_foreign_key "check_metrics", "check_reports", column: ["report_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_metrics_report", on_delete: :cascade
  add_foreign_key "check_metrics", "check_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "check_reports", "check_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "check_runs", "check_runs", column: ["parent_run_id", "repo_id"], primary_key: ["id", "repo_id"], name: "fk_check_run_parent"
  add_foreign_key "check_runs", "cicd_integration_repos", column: ["integration_repo_id", "integration_id", "repo_id"], primary_key: ["id", "integration_id", "repo_id"], name: "fk_check_run_binding"
  add_foreign_key "check_runs", "cicd_integrations", column: "integration_id"
  add_foreign_key "check_runs", "pull_requests"
  add_foreign_key "check_runs", "repos"
  add_foreign_key "check_runs", "users", column: "triggered_by_id"
  add_foreign_key "check_steps", "check_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "check_steps", "check_steps", column: ["parent_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_step_parent"
  add_foreign_key "check_test_results", "check_reports", column: ["report_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_test_results_report", on_delete: :cascade
  add_foreign_key "check_test_results", "check_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "check_test_results", "check_steps", column: ["step_id", "run_id"], primary_key: ["id", "run_id"], name: "fk_check_test_results_step"
  add_foreign_key "cicd_integration_events", "cicd_integrations", column: "integration_id"
  add_foreign_key "cicd_integration_events", "repos"
  add_foreign_key "cicd_integration_repos", "cicd_integrations", column: "integration_id"
  add_foreign_key "cicd_integration_repos", "repos"
  add_foreign_key "cicd_integrations", "users", column: "bot_user_id"
  add_foreign_key "deployment_environments", "deployments", column: ["current_deployment_id", "id"], primary_key: ["id", "environment_id"], name: "fk_environment_current_deployment"
  add_foreign_key "deployment_environments", "repos"
  add_foreign_key "deployment_pull_requests", "deployments", on_delete: :cascade
  add_foreign_key "deployment_pull_requests", "pull_requests"
  add_foreign_key "deployments", "check_runs", column: "run_id", on_delete: :nullify
  add_foreign_key "deployments", "check_runs", column: ["run_id", "repo_id"], primary_key: ["id", "repo_id"], name: "fk_deployment_run_repo"
  add_foreign_key "deployments", "cicd_integrations", column: "integration_id"
  add_foreign_key "deployments", "deployment_environments", column: ["environment_id", "repo_id"], primary_key: ["id", "repo_id"], name: "fk_deployment_repo_environment"
  add_foreign_key "deployments", "deployments", column: ["previous_deployment_id", "environment_id"], primary_key: ["id", "environment_id"], name: "fk_deployment_previous"
  add_foreign_key "deployments", "repos"
  add_foreign_key "deployments", "users", column: "deployed_by_id"
  add_foreign_key "personal_access_tokens", "users", on_delete: :cascade
  add_foreign_key "pr_gate_overrides", "pull_requests"
  add_foreign_key "pr_gate_overrides", "users"
  add_foreign_key "sprints", "teams"
  add_foreign_key "team_templates", "teams", on_delete: :cascade
  add_foreign_key "team_templates", "ticket_types", on_delete: :cascade
  add_foreign_key "teams", "ticket_priority_sets"
  add_foreign_key "teams", "ticket_state_sets"
  add_foreign_key "ticket_fields", "ticket_types", column: "ticket_field_set_id"
  add_foreign_key "ticket_priorities", "ticket_priority_sets"
  add_foreign_key "ticket_states", "ticket_state_sets"
  add_foreign_key "ticket_types", "ticket_priority_sets"
  add_foreign_key "ticket_types", "ticket_state_sets"
  add_foreign_key "tickets", "sprints"
  add_foreign_key "tickets", "ticket_types", column: "field_set_id"
  add_foreign_key "web_hooks", "users", column: "creator_id"
end
