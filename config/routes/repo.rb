
get  'repos/new',        to: 'repos#new',         as: :new_repo
get  'repos/check_path', to: 'repos#check_path',  as: :repos_check
post 'repos',            to: 'repos#create',       as: :repos

scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::ANY do
  # repo_path's default segment regex excludes '.', which would reject git
  # clients that address the repo with a `.git` suffix (e.g. `foo.git/info/refs`).
  # Gitskiff::RepoRouteConstraint#matches? strips the suffix before querying.
  scope ':repo_path', repo_path: /[^\/]+/, constraints: Gitskiff::RepoRouteConstraint.new do
    get '/', to: 'trees#show', as: :repo
    get 'cicd',                   to: 'repo_cicd#index',        as: :repo_cicd
    get 'cicd/runs/:id',          to: 'repo_cicd#show',         as: :repo_cicd_run, constraints: { id: /\d+/ }

    scope 'settings' do
      get    '/',             to: 'repo_settings#show',                    as: :repo_settings
      get    'basic',         to: 'repo_settings#basic',                   as: :repo_settings_basic
      patch  'basic',         to: 'repo_settings#update_basic',            as: :repo_settings_update_basic
      get    'features',      to: 'repo_settings#features',                as: :repo_settings_features
      patch  'features',      to: 'repo_settings#update_features',         as: :repo_settings_update_features
      get    'members',       to: 'repo_settings#members',                 as: :repo_settings_members
      get    'members/roles', to: 'repo_settings#roles',                   as: :repo_settings_roles
      get    'member_candidates', to: 'repo_settings#member_candidates',   as: :repo_settings_member_candidates
      post   'members',       to: 'repo_settings#create_member',           as: :repo_settings_create_member
      delete 'members/:id',   to: 'repo_settings#destroy_member',          as: :repo_settings_destroy_member, constraints: { id: /\d+/ }
      get    'branch_protection',          to: 'repo_settings#branch_protection',         as: :repo_settings_branch_protection
      post   'branch_protection',          to: 'repo_settings#create_branch_protection',  as: :repo_settings_create_branch_protection
      get    'branch_protection/:id/edit', to: 'repo_settings#edit_branch_protection',    as: :repo_settings_edit_branch_protection,    constraints: { id: /\d+/ }
      patch  'branch_protection/:id',      to: 'repo_settings#update_branch_protection',  as: :repo_settings_update_branch_protection,  constraints: { id: /\d+/ }
      patch  'branch_protection/:id/state', to: 'repo_settings#toggle_branch_protection_state', as: :repo_settings_toggle_branch_protection_state, constraints: { id: /\d+/ }
      delete 'branch_protection/:id',      to: 'repo_settings#destroy_branch_protection', as: :repo_settings_destroy_branch_protection, constraints: { id: /\d+/ }
      get    'web_hooks',              to: 'repo_settings#web_hooks',             as: :repo_settings_web_hooks
      post   'web_hooks',              to: 'repo_settings#create_web_hook',       as: :repo_settings_create_web_hook
      get    'web_hooks/:id',          to: 'repo_settings#web_hook',              as: :repo_settings_web_hook,          constraints: { id: /\d+/ }
      patch  'web_hooks/:id',          to: 'repo_settings#update_web_hook',       as: :repo_settings_update_web_hook,   constraints: { id: /\d+/ }
      delete 'web_hooks/:id',          to: 'repo_settings#destroy_web_hook',      as: :repo_settings_destroy_web_hook,  constraints: { id: /\d+/ }
      post   'web_hooks/:id/test',     to: 'repo_settings#test_web_hook',         as: :repo_settings_test_web_hook,     constraints: { id: /\d+/ }
      get    'web_hooks/:id/deliveries', to: 'repo_settings#web_hook_deliveries', as: :repo_settings_web_hook_deliveries, constraints: { id: /\d+/ }
      post   'web_hooks/:id/deliveries/:delivery_id/redeliver', to: 'repo_settings#redeliver_web_hook',
                                        as: :repo_settings_redeliver_web_hook, constraints: { id: /\d+/, delivery_id: /\d+/ }
      get    'cicd',                   to: 'repo_cicd_settings#index',            as: :repo_settings_cicd
      get    'cicd/bindings/new',      to: 'repo_cicd_settings#new',              as: :repo_settings_cicd_new_binding
      post   'cicd/bindings',          to: 'repo_cicd_settings#create',           as: :repo_settings_cicd_bindings
      get    'cicd/bindings/:id/edit', to: 'repo_cicd_settings#edit',             as: :repo_settings_cicd_edit_binding, constraints: { id: /\d+/ }
      patch  'cicd/bindings/:id',      to: 'repo_cicd_settings#update',           as: :repo_settings_cicd_binding, constraints: { id: /\d+/ }
      get    'deploy_keys',            to: 'repo_settings#deploy_keys',           as: :repo_settings_deploy_keys
      post   'deploy_keys',            to: 'repo_settings#create_deploy_key',     as: :repo_settings_create_deploy_key
      delete 'deploy_keys/:id',        to: 'repo_settings#destroy_deploy_key',    as: :repo_settings_destroy_deploy_key, constraints: { id: /\d+/ }
      patch  'deploy_keys/:id/toggle_enabled', to: 'repo_settings#toggle_deploy_key', as: :repo_settings_toggle_deploy_key, constraints: { id: /\d+/ }
      get    'push_rules',             to: 'repo_settings#push_rules',            as: :repo_settings_push_rules
      patch  'push_rules',             to: 'repo_settings#update_push_rules',     as: :repo_settings_update_push_rules
      get    'readonly_files',         to: 'repo_settings#readonly_files',        as: :repo_settings_readonly_files
      post   'readonly_files',         to: 'repo_settings#create_readonly_file',  as: :repo_settings_create_readonly_file
      delete 'readonly_files/:id',     to: 'repo_settings#destroy_readonly_file', as: :repo_settings_destroy_readonly_file, constraints: { id: /\d+/ }
      get    'lfs_files',               to: 'repo_settings#lfs_files',             as: :repo_settings_lfs_files
      get    'danger',                 to: 'repo_settings#danger_zone',           as: :repo_settings_danger
      patch  'visibility',             to: 'repo_settings#update_visibility',     as: :repo_settings_update_visibility
      patch  'archive',                to: 'repo_settings#update_archive',        as: :repo_settings_update_archive
      post   'transfer',               to: 'repo_settings#transfer_repo',         as: :repo_settings_transfer
      post   'clear',                  to: 'repo_settings#clear_repo',            as: :repo_settings_clear
      delete 'danger',                 to: 'repo_settings#destroy_repo',          as: :repo_settings_destroy
    end

    get    'new_file',                         to: 'blobs#new',            as: :repo_new_file
    post   'files',                            to: 'blobs#create',         as: :repo_create_file
    get    'upload_files',                     to: 'blobs#upload',         as: :repo_upload_files
    post   'upload_files',                     to: 'blobs#commit_upload',  as: :repo_commit_upload
    get    'blob/:blob_id',                    to: 'blobs#show',           as: :repo_blob,              constraints: { blob_id: /[0-9a-f]{4,64}/ }
    get    'blob/:blob_id/edit',               to: 'blobs#edit',           as: :repo_blob_edit,         constraints: { blob_id: /[0-9a-f]{4,64}/ }
    post   'blob/:blob_id/preview',            to: 'blobs#preview',        as: :repo_blob_preview,      constraints: { blob_id: /[0-9a-f]{4,64}/ }
    patch  'blob/:blob_id',                    to: 'blobs#update',         as: :repo_blob_update,       constraints: { blob_id: /[0-9a-f]{4,64}/ }
    get    'blame',                            to: 'blames#show',          as: :repo_blame
    get    'branches',                         to: 'branches#index',       as: :repo_branches
    post   'branches',                         to: 'branches#create',      as: :repo_create_branch
    # Git branch names can contain slashes and dots; capture the entire ref,
    # without interpreting its suffix as a response format.
    delete 'branches/*branch_name',            to: 'branches#destroy',     as: :repo_delete_branch,     format: false
    get    'tags',                             to: 'tags#index',           as: :repo_tags
    post   'tags',                             to: 'tags#create',          as: :repo_create_tag
    delete 'tags/:tag_name',                   to: 'tags#destroy',         as: :repo_delete_tag,        constraints: { tag_name: /[^\/]+/ }
    patch  'tags/:tag_name/message',           to: 'tags#update_message',  as: :repo_update_tag_message, constraints: { tag_name: /[^\/]+/ }
    get    'tags/:tag_name/archive',           to: 'tags#archive',         as: :repo_tag_archive,       constraints: { tag_name: /[^\/]+/ }
    get    'releases',                         to: 'releases#index',       as: :repo_releases
    get    'releases/new',                     to: 'releases#new',         as: :repo_new_release
    post   'releases',                         to: 'releases#create',      as: :repo_create_release
    get    'releases/:id',                     to: 'releases#show',        as: :repo_release,           constraints: { id: /\d+/ }
    get    'releases/:id/edit',                to: 'releases#edit',        as: :repo_edit_release,      constraints: { id: /\d+/ }
    patch  'releases/:id',                     to: 'releases#update',      as: :repo_update_release,    constraints: { id: /\d+/ }
    delete 'releases/:id',                     to: 'releases#destroy',     as: :repo_delete_release,    constraints: { id: /\d+/ }
    get    'commit/:sha',                      to: 'commits#show',         as: :repo_commit,            constraints: { sha: /[0-9a-f]{4,64}/ }
    get    'commit_file',                      to: 'commits#file_content', as: :repo_commit_file
    get    'commits',                          to: 'commits#index',        as: :repo_commits
    get    'insights',                         to: 'insights#traffic',      as: :repo_insights
    get    'insights/contributors',            to: 'insights#contributors', as: :repo_insights_contributors
    get    'insights/activity',                to: 'insights#activity',     as: :repo_insights_activity
    get    'insights/languages',               to: 'insights#languages',    as: :repo_insights_languages
    get    'compare/*refs',                    to: 'diffs#compare',        as: :repo_compare,           format: false
    get    'diffs/file_content',               to: 'diffs#file_content',   as: :repo_diff_file_content
    get    'diffs/compare_commits',            to: 'diffs#compare_commits', as: :repo_compare_commits
    get    'diffs/compare_diffs',              to: 'diffs#compare_diffs',  as: :repo_compare_diffs
    get    'files/search',                     to: 'trees#files_search',   as: :repo_files_search
    get    'logs_tree/*ref_and_path',          to: 'trees#logs_tree',      as: :repo_logs_tree,         format: false
    get    'raw/:blob_id',                     to: 'blobs#raw',            as: :repo_raw,               constraints: { blob_id: /[0-9a-f]{4,64}/ }
    get    'lfs/:oid/download',                 to: 'blobs#download_lfs',   as: :repo_lfs_download,      constraints: { oid: /[0-9a-f]{64}/ }
    get    'refs',                             to: 'trees#refs',           as: :repo_refs
    get    'tree/*ref_and_path',               to: 'trees#tree',           as: :repo_tree,              format: false

    get    'wiki',                             to: 'wikis#show',           as: :repo_wiki
    post   'wiki/init',                        to: 'wikis#init',           as: :repo_wiki_init_html
    get    'wiki/new',                         to: 'wikis#new_page',       as: :repo_wiki_new
    get    'wiki/pages/:sort_id/edit',         to: 'wikis#edit',           as: :repo_wiki_edit
    get    'wiki/pages/:sort_id/history/:sha', to: 'wikis#version',        as: :repo_wiki_version
    get    'wiki/pages/:sort_id/history',      to: 'wikis#history',        as: :repo_wiki_history
    get    'wiki/pages/:sort_id',              to: 'wikis#page',           as: :repo_wiki_page
    post   'wiki/pages',                       to: 'wikis#create',         as: :repo_wiki_create
    put    'wiki/pages/:sort_id',              to: 'wikis#update',         as: :repo_wiki_update_page
    patch  'wiki/pages/:sort_id/title',        to: 'wikis#update_title',   as: :repo_wiki_update_title
    delete 'wiki/pages/:sort_id',              to: 'wikis#delete_page',    as: :repo_wiki_delete_page
    get    'wiki/search',                      to: 'wikis#search',         as: :repo_wiki_search

    # Personal-repository issues (flat, owned by the repository). A team
    # repository's tab is /tickets: the team tickets bound to it, every other
    # page of them under the team (RepoIssuesController redirects).
    get    'tickets',                   to: 'repo_issues#index',                as: :repo_tickets, defaults: { tickets_tab: true }
    get    'issues',                    to: 'repo_issues#index',                as: :repo_issues
    get    'issues/new',                to: 'repo_issues#new',                  as: :new_repo_issue
    post   'issues',                    to: 'repo_issues#create',               as: :repo_issues_create
    get    'issues/:id',                to: 'repo_issues#show',                 as: :repo_issue,                      constraints: { id: /\d+/ }
    put    'issues/:id',                to: 'repo_issues#update',               as: :repo_issue_update,               constraints: { id: /\d+/ }
    put    'issues/:id/assignee',       to: 'repo_issues#update_assignee',      as: :repo_issue_update_assignee,      constraints: { id: /\d+/ }
    put    'issues/:id/collaborators',  to: 'repo_issues#update_collaborators', as: :repo_issue_update_collaborators, constraints: { id: /\d+/ }
    delete 'issues/:id',                to: 'repo_issues#destroy',              as: :repo_issue_destroy,              constraints: { id: /\d+/ }
    scope 'issues/:id', controller: :repo_issue_discussions, as: :repo_issue, constraints: { id: /\d+/ } do
      concerns :discussable
    end

    get    'pulls',       to: 'pull_requests#index',            as: :repo_pull_requests
    get    'pull/new',    to: 'repo_pull_requests#new',         as: :repo_new_pull_request
    post   'pull/draft',  to: 'repo_pull_requests#save_draft',  as: :repo_pull_request_draft
    post   'pull',        to: 'repo_pull_requests#create',      as: :repo_create_pull_request
    get    'pull/ticket_candidates', to: 'pull_requests/ticket_candidates#index', as: :repo_pull_request_ticket_candidates
    get    'pull/:iid',   to: 'repo_pull_requests#show',        as: :repo_pull_request
    patch  'pull/:iid',   to: 'repo_pull_requests#update',      as: :repo_update_pull_request
    post   'pull/:iid/merge',        to: 'repo_pull_requests#merge',        as: :repo_merge_pull_request
    post   'pull/:iid/close',        to: 'repo_pull_requests#close',        as: :repo_close_pull_request
    post   'pull/:iid/reopen',       to: 'repo_pull_requests#reopen',       as: :repo_reopen_pull_request
    post   'pull/:iid/toggle_draft', to: 'repo_pull_requests#toggle_draft', as: :repo_toggle_draft_pull_request
    get    'pull/:iid/conversations', to: 'pull_requests/conversations#index', as: :repo_pull_request_conversations
    get    'pull/:iid/mention_candidates', to: 'pull_requests/mention_candidates#index', as: :repo_pull_request_mention_candidates
    get    'pull/:iid/checks',         to: 'pull_requests/checks#show',    as: :repo_pull_request_checks
    get    'pull/:iid/merge_box',      to: 'pull_requests/checks#merge_box', as: :repo_pull_request_merge_box
    post   'pull/:iid/checks/rerun',   to: 'pull_requests/checks#rerun',   as: :repo_pull_request_checks_rerun
    get    'pull/:iid/conversations/earlier', to: 'pull_requests/conversations#earlier', as: :repo_pull_request_conversations_earlier

    post   'pull/:iid/review/accept',  to: 'pull_requests/reviews#accept',  as: :repo_pull_request_review_accept
    post   'pull/:iid/review/reject',  to: 'pull_requests/reviews#reject',  as: :repo_pull_request_review_reject
    post   'pull/:iid/review/neutral', to: 'pull_requests/reviews#neutral', as: :repo_pull_request_review_neutral
    post   'pull/:iid/review/submit',  to: 'pull_requests/reviews#submit',  as: :repo_pull_request_review_submit
    post   'pull/:iid/review/dismiss', to: 'pull_requests/reviews#dismiss', as: :repo_pull_request_review_dismiss

    post   'comments',      to: 'pull_requests/comments#create',  as: :repo_comments
    patch  'comments/:id',  to: 'pull_requests/comments#update',  as: :repo_comment,          constraints: { id: /\d+/ }
    delete 'comments/:id',  to: 'pull_requests/comments#destroy', constraints: { id: /\d+/ }

    patch  'diff_positions/:id/resolve',   to: 'pull_requests/diff_positions#resolve',   as: :repo_resolve_diff_position,   constraints: { id: /\d+/ }
    patch  'diff_positions/:id/unresolve', to: 'pull_requests/diff_positions#unresolve', as: :repo_unresolve_diff_position, constraints: { id: /\d+/ }
  end
end
