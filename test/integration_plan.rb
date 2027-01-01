# frozen_string_literal: true

# The execution plan of the whole test suite — the single source of the
# order tests run in (see docs/testing/integration_test_plan.md §7). Plain Ruby, no
# Rails: test/support/test_ordering.rb sorts the loaded test classes by it,
# and the stage / lane runner reads it before any app code is loaded.
#
#   stage — runs after every lane of the previous stage finished
#   lane  — a sequence of test files that run one after another; the lanes
#           of one stage are independent of each other
#
# Every test file is listed exactly once (test/integration_plan_test.rb
# checks it, and running a class whose file is missing aborts the run).
# Where a new file goes:
#   - defines stub classes for the application  → standalone stage
#   - changes global state (system_settings, base roles)  → settings stage
#   - compares totals over a scope other lanes write to (all tickets /
#     repos of a team, a user's /user lists) → any lane, but the class
#     builds that scope of its own (IntegrationTests::Fixtures.create_team /
#     create_user) instead of reading the demo team or alice
#   - pushes with a real git client (RailsServer, push queue) → git lane
#   - anything else → the lane with the least run time
module IntegrationPlan
  STAGES = [
    {
      name: 'standalone',
      lanes: {
        # Built on stub classes instead of the application: bin/integration-run
        # starts this lane with plain ruby, without booting Rails
        standalone: %w[
          services/cicd/configuration_test.rb
          views/cicd_ui_rendering_test.rb
          controllers/cicd_controller_test.rb
          lib/theme_tokens_test.rb
        ]
      }
    },
    {
      name: 'settings',
      lanes: {
        # Rewrite system_settings, which the mail interceptor and the
        # sign-up / login paths of every other class read
        settings: %w[
          models/system_setting_test.rb
          models/readonly_item_test.rb
          mailers/devise_mailer_test.rb
          mailers/system_mail_interceptor_test.rb
          integration/admin/system_settings_test.rb
          integration/admin/anonymous_git_access_test.rb
          integration/admin/panels_test.rb
          jobs/cleanup_jobs_test.rb
          integration/cicd/ci_seed_test.rb
        ]
      }
    },
    {
      name: 'main',
      lanes: {
        # The only lane allowed to push with a git client: the in-process
        # RailsServer port and the post-receive queue are single. Git clients
        # enter through the integration nginx; large_transfer_test moves a
        # few hundred MB, so it runs last (INTEGRATION_LARGE_TRANSFERS=0 skips it)
        git: %w[
          integration/git/http_push_pull_test.rb
          integration/git/ssh_test.rb
          integration/git/transport_features_test.rb
          integration/git/lfs_test.rb
          integration/git/push_rules_test.rb
          integration/git/push_validation_objects_test.rb
          integration/git/post_receive_test.rb
          integration/git/repo_backup_test.rb
          integration/nginx/routing_test.rb
          integration/api/v2/repo_lifecycle_test.rb
          integration/repos/transfer_test.rb
          jobs/gpg_signature_jobs_test.rb
          integration/nginx/large_transfer_test.rb
        ],
        pulls: %w[
          integration/api/v2/pulls_test.rb
          integration/api/v2/repo_issues_test.rb
          integration/knowledge_bases/file_service_test.rb
          integration/knowledge_bases/entries_web_test.rb
          integration/pulls/web_review_merge_test.rb
          integration/pulls/review_verdicts_test.rb
          integration/accounts/public_pages_test.rb
          integration/pulls/web_pages_test.rb
          integration/pulls/ticket_links_test.rb
          integration/pulls/state_transitions_test.rb
          services/repos/code_owners/check_service_test.rb
          integration/namespaces/web_test.rb
        ],
        code: %w[
          integration/api/v2/repos_test.rb
          integration/api/v2/refs_test.rb
          integration/repos/blame_test.rb
          integration/repos/settings_test.rb
          integration/repos/web_writes_test.rb
          integration/repos/web_edit_test.rb
          integration/repos/clear_repo_test.rb
          integration/repos/insights_test.rb
          integration/knowledge_bases/discussions_test.rb
          integration/markdown_uploads_test.rb
          integration/release_archive_minio_test.rb
          services/releases_create_service_test.rb
          services/activities_test.rb
          services/users/theme_service_test.rb
          integration/admin/users_test.rb
          integration/admin/repos_test.rb
          integration/admin/teams_test.rb
          integration/repos/refs_pages_test.rb
        ],
        tickets: %w[
          integration/api/v2/tickets_test.rb
          services/tickets/create_service_test.rb
          services/tickets/update_service_test.rb
          services/tickets/show_service_test.rb
          services/tickets/destroy_service_test.rb
          integration/team_tickets_create_test.rb
          integration/team_tickets_filter_test.rb
          integration/team_tickets_show_test.rb
          integration/error_pages_test.rb
          integration/tickets/calendar_days_test.rb
          integration/tickets/recycle_bin_test.rb
          integration/tickets/tree_and_links_test.rb
          integration/tickets/config_test.rb
          integration/tickets/filters_test.rb
          integration/tickets/web_discussions_test.rb
          integration/tickets/settings_pages_test.rb
          integration/repos/issues_web_test.rb
          integration/repos/settings_web_test.rb
          integration/accounts/home_pages_test.rb
          integration/quick_navigation_menu_test.rb
          integration/manual_test.rb
          integration/accounts/events_feed_test.rb
          integration/repos/code_pages_test.rb
          integration/repos/code_search_test.rb
          models/sprint_test.rb
          models/ticket_test.rb
          models/ticket_ident_test.rb
          integration/team_sprints_crud_test.rb
          integration/sprints/planning_test.rb
          integration/sprints/board_phase_test.rb
          integration/api/v2/sprints_test.rb
          integration/api/v2/knowledge_bases_test.rb
          integration/api/v2/attachments_test.rb
          integration/mail/notification_mails_test.rb
          integration/api/v2/namespaces_test.rb
          policies/application_policy_test.rb
          models/repo_member_test.rb
          models/team_role_test.rb
          models/kb_entry_test.rb
          models/kb_document_test.rb
          services/search/query_test.rb
          services/search/highlight_test.rb
          services/search/knowledge_bases/full_text_service_test.rb
          models/ticket_search_test.rb
          services/search/ticket_indexer_test.rb
          services/search/ticket_backfill_task_test.rb
          services/search/tickets/full_text_service_test.rb
          services/search/tickets/headlines_test.rb
          policies/team_policy_test.rb
          policies/repo_policy_test.rb
          policies/ticket_policy_test.rb
          policies/pull_request_policy_test.rb
          policies/branch_policy_test.rb
          policies/repo_member_policy_test.rb
          policies/comment_policy_test.rb
          policies/namespace_and_kb_policy_test.rb
        ],
        misc: %w[
          integration_plan_test.rb
          integration/teams/lifecycle_test.rb
          integration/teams/role_matrix_test.rb
          integration/team_code_activity_test.rb
          integration/notifications/webhooks_test.rb
          integration/notifications/inbox_test.rb
          integration/mentions/candidates_test.rb
          integration/pulls/merge_methods_test.rb
          integration/pulls/revert_test.rb
          integration/pulls/conflicts_test.rb
          lib/gitskiff/url_blocker_test.rb
          lib/gitskiff/schema_canonicalizer_test.rb
          lib/gitskiff/submodule_links_test.rb
          lib/gitskiff/path_rules_test.rb
          lib/mentions/parser_test.rb
          lib/kb_notifications_test.rb
          lib/system_templates_test.rb
          lib/git_object/commit_test.rb
          lib/git_object/user_test.rb
          lib/gitskiff/highlight_test.rb
          integration/api/v2/openapi_spec_test.rb
          integration/api/v2/mcp_tokens_test.rb
          integration/oauth_discovery_test.rb
          integration/oauth_authorization_flow_test.rb
          integration/oauth_applications_management_test.rb
          integration/api/v1/internal/oauth_test.rb
          integration/api/v1/internal/gitaly_test.rb
          models/git_push_receipt_test.rb
          models/branch_test.rb
          jobs/git/post_receive_job_test.rb
          jobs/git/process_commit_messages_job_test.rb
          jobs/git/mark_repo_changed_job_test.rb
          jobs/git/trash_cleanup_job_test.rb
          jobs/git/backup_repository_job_test.rb
          jobs/git/backup_repositories_job_test.rb
          services/repo_backups/lock_test.rb
          services/repo_backups/slots_test.rb
          services/repo_backups/planner_test.rb
          services/repo_backups/runner_test.rb
          services/repo_backups/verifier_test.rb
          services/tickets/commit_prefix_linker_test.rb
          services/git_api/push_validation_service_test.rb
          integration/api/v1/internal/ssh_test.rb
          integration/api/v1/internal/git_api_test.rb
          models/oauth_access_token_test.rb
          jobs/oauth/dynamic_client_cleanup_job_test.rb
          mailers/dispatcher/mailer_test.rb
          serializers/webhooks/v1/payload_test.rb
          lib/markdown/sanitizer_test.rb
          services/lfsd/client_test.rb
          services/lfsd/backfill_service_test.rb
          jobs/lfsd/unlink_repo_job_test.rb
          integration/api/v2/users_test.rb
          integration/accounts/keys_test.rb
          integration/accounts/auth_test.rb
          integration/accounts/profile_test.rb
          integration/teams/administration_test.rb
          integration/path_history_test.rb
          integration/knowledge_bases/web_pages_test.rb
          integration/repos/protection_hooks_web_test.rb
          integration/api/v1/internal/subversion_test.rb
          integration/admin/sidekiq_test.rb
          models/cicd_models_test.rb
          models/concerns/jsonb_fields_test.rb
          lib/seeder/demo_ticket_data_test.rb
          lib/seeder/demo_ticket_notifications_test.rb
          lib/seeder/demo_pull_requests_test.rb
          config/ticket_vocabulary_test.rb
          views/view_comment_test.rb
          lib/markdown/rendering_test.rb
          javascript/mermaid_source_test.rb
          lib/gitskiff/regex_test.rb
          helpers/time_helper_test.rb
          lib/local_day_test.rb
          config/compose_test.rb
          services/repo_backups/schedule_test.rb
          config/sidekiq_cron_test.rb
          models/cicd/schema_test.rb
          jobs/cicd/timeout_sweep_job_test.rb
          integration/cicd/trigger_test.rb
          integration/api/v1/hooks/cicd_runs_test.rb
          integration/cicd/pages_test.rb
          integration/cicd/merge_gate_test.rb
        ]
      }
    }
  ].freeze

  module_function

  # Files that run outside Rails (see the standalone stage)
  def standalone_files
    STAGES.flat_map { |stage| stage[:lanes].fetch(:standalone, []) }
  end

  # Test files (relative to test/) in execution order
  def files
    @files ||= STAGES.flat_map { |stage| stage[:lanes].values.flatten }.freeze
  end

  # Position of a test file (relative to test/) in the plan, nil when unplanned
  def position(file)
    @positions ||= files.each_with_index.to_h
    @positions[file]
  end
end
