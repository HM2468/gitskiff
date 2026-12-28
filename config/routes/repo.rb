
get  'repos/new',        to: 'repos#new',         as: :new_repo
get  'repos/check_path', to: 'repos#check_path',  as: :repos_check
post 'repos',            to: 'repos#create',       as: :repos

scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::ANY do
  # repo_path's default segment regex excludes '.', which would reject git
  # clients that address the repo with a `.git` suffix (e.g. `foo.git/info/refs`).
  # Gitskiff::RepoRouteConstraint#matches? strips the suffix before querying.
  scope ':repo_path', repo_path: /[^\/]+/, constraints: Gitskiff::RepoRouteConstraint.new do
    get '/', to: 'repos/trees#show', as: :repo
    get 'cicd',                   to: 'repos/cicd#index',        as: :repo_cicd
    get 'cicd/runs/:id',          to: 'repos/cicd#show',         as: :repo_cicd_run, constraints: { id: /\d+/ }

    scope 'settings' do
      get    '/',             to: 'repos/settings#show',                    as: :repo_settings
      get    'basic',         to: 'repos/settings#basic',                   as: :repo_settings_basic
      patch  'basic',         to: 'repos/settings#update_basic',            as: :repo_settings_update_basic
      get    'features',      to: 'repos/settings#features',                as: :repo_settings_features
      patch  'features',      to: 'repos/settings#update_features',         as: :repo_settings_update_features
      get    'members',       to: 'repos/settings#members',                 as: :repo_settings_members
      get    'members/roles', to: 'repos/settings#roles',                   as: :repo_settings_roles
      get    'member_candidates', to: 'repos/settings#member_candidates',   as: :repo_settings_member_candidates
      post   'members',       to: 'repos/settings#create_member',           as: :repo_settings_create_member
      delete 'members/:id',   to: 'repos/settings#destroy_member',          as: :repo_settings_destroy_member, constraints: { id: /\d+/ }
      get    'branch_protection',          to: 'repos/settings#branch_protection',         as: :repo_settings_branch_protection
      post   'branch_protection',          to: 'repos/settings#create_branch_protection',  as: :repo_settings_create_branch_protection
      get    'branch_protection/:id/edit', to: 'repos/settings#edit_branch_protection',    as: :repo_settings_edit_branch_protection,    constraints: { id: /\d+/ }
      patch  'branch_protection/:id',      to: 'repos/settings#update_branch_protection',  as: :repo_settings_update_branch_protection,  constraints: { id: /\d+/ }
      patch  'branch_protection/:id/state', to: 'repos/settings#toggle_branch_protection_state', as: :repo_settings_toggle_branch_protection_state, constraints: { id: /\d+/ }
      delete 'branch_protection/:id',      to: 'repos/settings#destroy_branch_protection', as: :repo_settings_destroy_branch_protection, constraints: { id: /\d+/ }
      get    'web_hooks',              to: 'repos/settings#web_hooks',             as: :repo_settings_web_hooks
      post   'web_hooks',              to: 'repos/settings#create_web_hook',       as: :repo_settings_create_web_hook
      get    'web_hooks/:id',          to: 'repos/settings#web_hook',              as: :repo_settings_web_hook,          constraints: { id: /\d+/ }
      patch  'web_hooks/:id',          to: 'repos/settings#update_web_hook',       as: :repo_settings_update_web_hook,   constraints: { id: /\d+/ }
      delete 'web_hooks/:id',          to: 'repos/settings#destroy_web_hook',      as: :repo_settings_destroy_web_hook,  constraints: { id: /\d+/ }
      post   'web_hooks/:id/test',     to: 'repos/settings#test_web_hook',         as: :repo_settings_test_web_hook,     constraints: { id: /\d+/ }
      get    'web_hooks/:id/deliveries', to: 'repos/settings#web_hook_deliveries', as: :repo_settings_web_hook_deliveries, constraints: { id: /\d+/ }
      post   'web_hooks/:id/deliveries/:delivery_id/redeliver', to: 'repos/settings#redeliver_web_hook',
                                        as: :repo_settings_redeliver_web_hook, constraints: { id: /\d+/, delivery_id: /\d+/ }
      get    'cicd',                   to: 'repos/cicd_settings#index',            as: :repo_settings_cicd
      get    'cicd/bindings/new',      to: 'repos/cicd_settings#new',              as: :repo_settings_cicd_new_binding
      post   'cicd/bindings',          to: 'repos/cicd_settings#create',           as: :repo_settings_cicd_bindings
      get    'cicd/bindings/:id/edit', to: 'repos/cicd_settings#edit',             as: :repo_settings_cicd_edit_binding, constraints: { id: /\d+/ }
      patch  'cicd/bindings/:id',      to: 'repos/cicd_settings#update',           as: :repo_settings_cicd_binding, constraints: { id: /\d+/ }
      get    'deploy_keys',            to: 'repos/settings#deploy_keys',           as: :repo_settings_deploy_keys
      post   'deploy_keys',            to: 'repos/settings#create_deploy_key',     as: :repo_settings_create_deploy_key
      delete 'deploy_keys/:id',        to: 'repos/settings#destroy_deploy_key',    as: :repo_settings_destroy_deploy_key, constraints: { id: /\d+/ }
      patch  'deploy_keys/:id/toggle_enabled', to: 'repos/settings#toggle_deploy_key', as: :repo_settings_toggle_deploy_key, constraints: { id: /\d+/ }
      get    'push_rules',             to: 'repos/settings#push_rules',            as: :repo_settings_push_rules
      patch  'push_rules',             to: 'repos/settings#update_push_rules',     as: :repo_settings_update_push_rules
      get    'readonly_files',         to: 'repos/settings#readonly_files',        as: :repo_settings_readonly_files
      post   'readonly_files',         to: 'repos/settings#create_readonly_file',  as: :repo_settings_create_readonly_file
      delete 'readonly_files/:id',     to: 'repos/settings#destroy_readonly_file', as: :repo_settings_destroy_readonly_file, constraints: { id: /\d+/ }
      get    'danger',                 to: 'repos/settings#danger_zone',           as: :repo_settings_danger
      patch  'visibility',             to: 'repos/settings#update_visibility',     as: :repo_settings_update_visibility
      patch  'archive',                to: 'repos/settings#update_archive',        as: :repo_settings_update_archive
      post   'transfer',               to: 'repos/settings#transfer_repo',         as: :repo_settings_transfer
      post   'gc',                     to: 'repos/settings#run_git_gc',            as: :repo_settings_git_gc
      delete 'gc',                     to: 'repos/settings#cancel_git_gc',         as: :repo_settings_cancel_git_gc
      post   'clear',                  to: 'repos/settings#clear_repo',            as: :repo_settings_clear
      delete 'danger',                 to: 'repos/settings#destroy_repo',          as: :repo_settings_destroy
    end

    get    'new_file',                         to: 'repos/blobs#new',            as: :repo_new_file
    post   'files',                            to: 'repos/blobs#create',         as: :repo_create_file
    get    'upload_files',                     to: 'repos/blobs#upload',         as: :repo_upload_files
    post   'upload_files',                     to: 'repos/blobs#commit_upload',  as: :repo_commit_upload
    get    'blob/:blob_id',                    to: 'repos/blobs#show',           as: :repo_blob,              constraints: { blob_id: /[0-9a-f]{4,64}/ }
    get    'blob/:blob_id/edit',               to: 'repos/blobs#edit',           as: :repo_blob_edit,         constraints: { blob_id: /[0-9a-f]{4,64}/ }
    post   'blob/:blob_id/preview',            to: 'repos/blobs#preview',        as: :repo_blob_preview,      constraints: { blob_id: /[0-9a-f]{4,64}/ }
    patch  'blob/:blob_id',                    to: 'repos/blobs#update',         as: :repo_blob_update,       constraints: { blob_id: /[0-9a-f]{4,64}/ }
    get    'blame',                            to: 'repos/blames#show',          as: :repo_blame
    get    'branches',                         to: 'repos/branches#index',       as: :repo_branches
    post   'branches',                         to: 'repos/branches#create',      as: :repo_create_branch
    # Git branch names can contain slashes and dots; capture the entire ref,
    # without interpreting its suffix as a response format.
    delete 'branches/*branch_name',            to: 'repos/branches#destroy',     as: :repo_delete_branch,     format: false
    get    'tags',                             to: 'repos/tags#index',           as: :repo_tags
    post   'tags',                             to: 'repos/tags#create',          as: :repo_create_tag
    delete 'tags/:tag_name',                   to: 'repos/tags#destroy',         as: :repo_delete_tag,        constraints: { tag_name: /[^\/]+/ }
    patch  'tags/:tag_name/message',           to: 'repos/tags#update_message',  as: :repo_update_tag_message, constraints: { tag_name: /[^\/]+/ }
    get    'tags/:tag_name/archive',           to: 'repos/tags#archive',         as: :repo_tag_archive,       constraints: { tag_name: /[^\/]+/ }
    get    'releases',                         to: 'repos/releases#index',       as: :repo_releases
    get    'releases/new',                     to: 'repos/releases#new',         as: :repo_new_release
    post   'releases',                         to: 'repos/releases#create',      as: :repo_create_release
    get    'releases/:id',                     to: 'repos/releases#show',        as: :repo_release,           constraints: { id: /\d+/ }
    get    'releases/:id/edit',                to: 'repos/releases#edit',        as: :repo_edit_release,      constraints: { id: /\d+/ }
    patch  'releases/:id',                     to: 'repos/releases#update',      as: :repo_update_release,    constraints: { id: /\d+/ }
    delete 'releases/:id',                     to: 'repos/releases#destroy',     as: :repo_delete_release,    constraints: { id: /\d+/ }
    get    'lfs_files',                        to: 'repos/lfs_files#index',       as: :repo_lfs_files
    get    'commit/:sha',                      to: 'repos/commits#show',         as: :repo_commit,            constraints: { sha: /[0-9a-f]{4,64}/ }
    get    'commit_file',                      to: 'repos/commits#file_content', as: :repo_commit_file
    get    'commits',                          to: 'repos/commits#index',        as: :repo_commits
    get    'insights',                         to: 'repos/insights#traffic',      as: :repo_insights
    get    'insights/contributors',            to: 'repos/insights#contributors', as: :repo_insights_contributors
    get    'insights/activity',                to: 'repos/insights#activity',     as: :repo_insights_activity
    get    'insights/languages',               to: 'repos/insights#languages',    as: :repo_insights_languages
    get    'insights/size',                    to: 'repos/insights#size',         as: :repo_insights_size
    post   'insights/size/recount',            to: 'repos/insights#recount_size', as: :repo_insights_recount_size
    get    'compare/*refs',                    to: 'repos/diffs#compare',        as: :repo_compare,           format: false
    get    'diffs/file_content',               to: 'repos/diffs#file_content',   as: :repo_diff_file_content
    get    'diffs/compare_commits',            to: 'repos/diffs#compare_commits', as: :repo_compare_commits
    get    'diffs/pull_preview',              to: 'repos/diffs#pull_preview',  as: :repo_pull_diff_preview
    get    'diffs/compare_diffs',              to: 'repos/diffs#compare_diffs',  as: :repo_compare_diffs
    get    'files/search',                     to: 'repos/trees#files_search',   as: :repo_files_search
    get    'search',                           to: 'repos/code_search#show',  as: :repo_code_search
    get    'logs_tree/*ref_and_path',          to: 'repos/trees#logs_tree',      as: :repo_logs_tree,         format: false
    get    'raw/:blob_id',                     to: 'repos/blobs#raw',            as: :repo_raw,               constraints: { blob_id: /[0-9a-f]{4,64}/ }
    get    'lfs/:oid/download',                 to: 'repos/blobs#download_lfs',   as: :repo_lfs_download,      constraints: { oid: /[0-9a-f]{64}/ }
    get    'refs',                             to: 'repos/trees#refs',           as: :repo_refs
    get    'tree/*ref_and_path',               to: 'repos/trees#tree',           as: :repo_tree,              format: false

    # Personal-repository issues (flat, owned by the repository). A team
    # repository's tab is /tickets: the team tickets bound to it, every other
    # page of them under the team (Repos::IssuesController redirects).
    get    'tickets',                   to: 'repos/issues#index',                as: :repo_tickets, defaults: { tickets_tab: true }
    get    'issues',                    to: 'repos/issues#index',                as: :repo_issues
    get    'issues/new',                to: 'repos/issues#new',                  as: :new_repo_issue
    post   'issues',                    to: 'repos/issues#create',               as: :repo_issues_create
    get    'issues/:id',                to: 'repos/issues#show',                 as: :repo_issue,                      constraints: { id: /\d+/ }
    put    'issues/:id',                to: 'repos/issues#update',               as: :repo_issue_update,               constraints: { id: /\d+/ }
    put    'issues/:id/assignee',       to: 'repos/issues#update_assignee',      as: :repo_issue_update_assignee,      constraints: { id: /\d+/ }
    put    'issues/:id/collaborators',  to: 'repos/issues#update_collaborators', as: :repo_issue_update_collaborators, constraints: { id: /\d+/ }
    delete 'issues/:id',                to: 'repos/issues#destroy',              as: :repo_issue_destroy,              constraints: { id: /\d+/ }
    scope 'issues/:id', controller: 'repos/issue_discussions', as: :repo_issue, constraints: { id: /\d+/ } do
      concerns :discussable
    end

    get    'pulls',       to: 'repos/pull_requests#index',            as: :repo_pull_requests
    get    'pull/new',    to: 'repos/pull_requests#new',         as: :repo_new_pull_request
    post   'pull/draft',  to: 'repos/pull_requests#save_draft',  as: :repo_pull_request_draft
    post   'pull',        to: 'repos/pull_requests#create',      as: :repo_create_pull_request
    get    'pull/ticket_candidates', to: 'repos/pull_requests/ticket_candidates#index', as: :repo_pull_request_ticket_candidates
    get    'pull/:iid',   to: 'repos/pull_requests#show',        as: :repo_pull_request
    patch  'pull/:iid',   to: 'repos/pull_requests#update',      as: :repo_update_pull_request
    post   'pull/:iid/merge',        to: 'repos/pull_requests#merge',        as: :repo_merge_pull_request
    post   'pull/:iid/revert',       to: 'repos/pull_requests#revert',       as: :repo_revert_pull_request
    post   'pull/:iid/close',        to: 'repos/pull_requests#close',        as: :repo_close_pull_request
    post   'pull/:iid/reopen',       to: 'repos/pull_requests#reopen',       as: :repo_reopen_pull_request
    post   'pull/:iid/toggle_draft', to: 'repos/pull_requests#toggle_draft', as: :repo_toggle_draft_pull_request
    get    'pull/:iid/conversations', to: 'repos/pull_requests/conversations#index', as: :repo_pull_request_conversations
    get    'pull/:iid/mention_candidates', to: 'repos/pull_requests/mention_candidates#index', as: :repo_pull_request_mention_candidates
    get    'pull/:iid/checks',         to: 'repos/pull_requests/checks#show',    as: :repo_pull_request_checks
    get    'pull/:iid/merge_box',      to: 'repos/pull_requests/checks#merge_box', as: :repo_pull_request_merge_box
    post   'pull/:iid/checks/rerun',   to: 'repos/pull_requests/checks#rerun',   as: :repo_pull_request_checks_rerun
    get    'pull/:iid/conversations/earlier', to: 'repos/pull_requests/conversations#earlier', as: :repo_pull_request_conversations_earlier

    post   'pull/:iid/review/accept',  to: 'repos/pull_requests/reviews#accept',  as: :repo_pull_request_review_accept
    post   'pull/:iid/review/reject',  to: 'repos/pull_requests/reviews#reject',  as: :repo_pull_request_review_reject
    post   'pull/:iid/review/neutral', to: 'repos/pull_requests/reviews#neutral', as: :repo_pull_request_review_neutral
    post   'pull/:iid/review/submit',  to: 'repos/pull_requests/reviews#submit',  as: :repo_pull_request_review_submit
    post   'pull/:iid/review/dismiss', to: 'repos/pull_requests/reviews#dismiss', as: :repo_pull_request_review_dismiss

    post   'comments',      to: 'repos/pull_requests/comments#create',  as: :repo_comments
    patch  'comments/:id',  to: 'repos/pull_requests/comments#update',  as: :repo_comment,          constraints: { id: /\d+/ }
    delete 'comments/:id',  to: 'repos/pull_requests/comments#destroy', constraints: { id: /\d+/ }

    patch  'diff_positions/:id/resolve',   to: 'repos/pull_requests/diff_positions#resolve',   as: :repo_resolve_diff_position,   constraints: { id: /\d+/ }
    patch  'diff_positions/:id/unresolve', to: 'repos/pull_requests/diff_positions#unresolve', as: :repo_unresolve_diff_position, constraints: { id: /\d+/ }
  end
end
