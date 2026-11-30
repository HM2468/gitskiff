# Team management — /teams/*

scope 'teams' do
  get  'new',            to: 'teams#new',            as: :new_teams
  post '/',              to: 'teams#create',          as: :teams
  get  'possible_names', to: 'teams#possible_names',  as: :possible_names_teams
end

scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::TEAM do
  # Team tickets
  get    'tickets/new',                to: 'team_tickets#new',                  as: :new_team_tickets
  post   'tickets',                    to: 'team_tickets#create',               as: :team_tickets
  put    'tickets/:id/recover',        to: 'team_tickets#recover',              as: :recover_team_ticket, constraints: { id: /\d+/ }
  delete 'tickets/:id/recycle_bin',    to: 'team_tickets#move_to_recycle_bin',  as: :team_ticket_recycle_bin, constraints: { id: /\d+/ }
  delete 'tickets/:id',                to: 'team_tickets#destroy',              as: :team_ticket, constraints: { id: /\d+/ }
  put    'tickets/:id',                to: 'team_tickets#update',               as: :team_ticket_update, constraints: { id: /\d+/ }
  put    'tickets/:id/assignee',       to: 'team_tickets#update_assignee',      as: :team_ticket_update_assignee, constraints: { id: /\d+/ }
  put    'tickets/:id/collaborators',  to: 'team_tickets#update_collaborators', as: :team_ticket_update_collaborators, constraints: { id: /\d+/ }
  put    'tickets/:id/repo',           to: 'team_tickets#update_repo',           as: :team_ticket_update_repo, constraints: { id: /\d+/ }
  get    'tickets/:id',                to: 'team_tickets#show',                 as: :team_ticket_show, constraints: { id: /\d+/ }
  get    'tickets/:id/children',       to: 'team_tickets#children',             as: :team_ticket_children, constraints: { id: /\d+/ }
  scope 'tickets/:id', controller: :team_ticket_discussions, as: :team_ticket, constraints: { id: /\d+/ } do
    concerns :discussable
  end

  # Team knowledge base — /:team/kb/*
  scope 'kb' do
    get    'entries/:id/children', to: 'team_knowledge_bases#children',      as: :team_kb_entry_children, constraints: { id: /\d+/ }
    post   'folders',              to: 'team_knowledge_bases#create_folder', as: :team_kb_folders
    post   'spaces',               to: 'team_knowledge_bases#create_space',  as: :team_kb_spaces
    patch  'entries/:id',          to: 'team_knowledge_bases#update_entry',  as: :team_kb_entry,          constraints: { id: /\d+/ }
    patch  'entries/:id/move',     to: 'team_knowledge_bases#move_entry',    as: :move_team_kb_entry,     constraints: { id: /\d+/ }
    put    'entries/:id/restore',  to: 'team_knowledge_bases#restore_entry', as: :restore_team_kb_entry,  constraints: { id: /\d+/ }
    delete 'entries/:id/purge',    to: 'team_knowledge_bases#purge_entry',   as: :purge_team_kb_entry,    constraints: { id: /\d+/ }
    delete 'entries/:id',          to: 'team_knowledge_bases#destroy_entry', constraints: { id: /\d+/ }
    get    'search',               to: 'team_knowledge_bases#search',        as: :team_kb_search
    get    'docs/:id',             to: 'team_knowledge_bases#show_doc',      as: :team_kb_doc,            constraints: { id: /\d+/ }
    get    'docs/:id/edit',        to: 'team_knowledge_bases#edit_doc',      as: :edit_team_kb_doc,       constraints: { id: /\d+/ }
    put    'docs/:id',             to: 'team_knowledge_bases#update_doc',    constraints: { id: /\d+/ }
    scope 'docs/:id', controller: :team_kb_doc_discussions, as: :team_kb_doc, constraints: { id: /\d+/ } do
      concerns :discussable
    end
  end

  # Team sprints
  get    'sprints/planning',     to: 'team_sprints#planning',     as: :team_sprints_planning
  patch  'sprints/move_tickets', to: 'team_sprints#move_tickets', as: :move_tickets_team_sprints
  get    'sprints/new',          to: 'team_sprints#new',          as: :new_team_sprint
  post   'sprints',              to: 'team_sprints#create',       as: :team_sprints
  post   'sprints/:id/start',    to: 'team_sprints#start',        as: :start_team_sprint,    constraints: { id: /\d+/ }
  post   'sprints/:id/complete', to: 'team_sprints#complete',     as: :complete_team_sprint, constraints: { id: /\d+/ }
  post   'sprints/:id/reopen',   to: 'team_sprints#reopen',       as: :reopen_team_sprint,   constraints: { id: /\d+/ }
  get    'sprints/:id',          to: 'team_sprints#show',         as: :team_sprint,          constraints: { id: /\d+/ }
  patch  'sprints/:id',          to: 'team_sprints#update',       as: :team_sprint_update,   constraints: { id: /\d+/ }
  delete 'sprints/:id',          to: 'team_sprints#destroy',      as: :delete_team_sprint,   constraints: { id: /\d+/ }

  # Team home routes — /:team/home/* (activity stream, open pull requests,
  # sprint tickets, trends)
  scope 'home' do
    get    '/',                    to: 'team_home#index',                as: :team_home
    get    'code_activity',        to: 'team_home#legacy_code_activity'
    get    'pull_requests',        to: 'team_home#pull_requests',        as: :team_home_pull_requests
    get    'sprint_tickets',       to: 'team_home#sprint_tickets',       as: :team_home_sprint_tickets
    patch  'sprint_tickets/:id/phase', to: 'team_home#change_sprint_ticket_phase', as: :team_home_sprint_ticket_phase,
          constraints: { id: /\d+/ }
    get    'trends',               to: 'team_home#trends',               as: :team_home_trends
    get    'repos',                to: 'team_repositories#index',        as: :team_home_repos
    get    'tickets',              to: 'team_tickets#index',             as: :team_home_tickets
    get    'knowledge_base',       to: 'team_knowledge_bases#index',     as: :team_home_knowledge_base
    get    'sprints',              to: 'team_sprints#index',             as: :team_home_sprints
    get    'members',              to: 'team_members#index',             as: :team_home_members
    get    'members/candidates',   to: 'team_members#candidates',        as: :team_member_candidates
    post   'members',              to: 'team_members#create',            as: :team_members_create
    patch  'members/:id/role',     to: 'team_members#update_role',       as: :team_member_role,     constraints: { id: /\d+/ }
    patch  'members/:id/remark',   to: 'team_members#update_remark',     as: :team_member_remark,   constraints: { id: /\d+/ }
    post   'members/:id/block',    to: 'team_members#block',             as: :team_member_block,    constraints: { id: /\d+/ }
    post   'members/:id/activate', to: 'team_members#activate',          as: :team_member_activate, constraints: { id: /\d+/ }
    delete 'members/:id',          to: 'team_members#destroy',           as: :team_member_destroy,  constraints: { id: /\d+/ }
    get    'settings',             to: 'team_settings#general',          as: :team_home_settings
  end

  # Team settings — /:team/settings/*
  scope 'settings' do
    get   'cicd',                                 to: 'team_cicd#index',          as: :team_cicd
    get   'cicd/integrations/new',                to: 'team_cicd#new',            as: :team_cicd_new
    post  'cicd/integrations',                    to: 'team_cicd#create',         as: :team_cicd_create
    get   'cicd/integrations/:id/edit',           to: 'team_cicd#edit',           as: :team_cicd_edit, constraints: { id: /\d+/ }
    patch 'cicd/integrations/:id',                to: 'team_cicd#update',         as: :team_cicd_update, constraints: { id: /\d+/ }
    post  'cicd/integrations/:id/test',           to: 'team_cicd#send_test',      as: :team_cicd_test, constraints: { id: /\d+/ }
    get   'cicd/integrations/:id/deliveries',     to: 'team_cicd#deliveries',     as: :team_cicd_deliveries, constraints: { id: /\d+/ }
    post  'cicd/integrations/:id/deliveries/:event_id/redeliver', to: 'team_cicd#redeliver',
          as: :team_cicd_redeliver, constraints: { id: /\d+/, event_id: /\d+/ }
    get     '/',                            to: 'team_settings#general',        as: :team_settings
    get     'ticket_priority',              to: 'ticket_priorities#index',      as: :team_ticket_priority_list
    post    'ticket_priority',              to: 'ticket_priorities#create',     as: :team_ticket_priority_create
    put     'ticket_priority/:set_id',      to: 'ticket_priorities#update',     as: :team_ticket_priority_update
    delete  'ticket_priority/:set_id',      to: 'ticket_priorities#destroy',    as: :team_ticket_priority_destroy
    get     'ticket_state',                 to: 'ticket_states#index',          as: :team_ticket_state_list
    post    'ticket_state',                 to: 'ticket_states#create',         as: :team_ticket_state_create
    put     'ticket_state/:set_id/toggle',  to: 'ticket_states#toggle',         as: :team_ticket_state_toggle
    put     'ticket_state/:set_id',         to: 'ticket_states#update',         as: :team_ticket_state_update
    delete  'ticket_state/:set_id',         to: 'ticket_states#destroy',        as: :team_ticket_state_destroy
    get     'ticket_type',                  to: 'ticket_types#index',           as: :team_ticket_type_list
    post    'ticket_type',                  to: 'ticket_types#create',          as: :team_ticket_type_create
    put     'ticket_type/:type_id',         to: 'ticket_types#update',          as: :team_ticket_type_update
    delete  'ticket_type/:type_id',         to: 'ticket_types#destroy',         as: :team_ticket_type_destroy
    get     'roles',                        to: 'team_roles#index',             as: :team_role_list
    get     'roles/new',                    to: 'team_roles#new',               as: :team_role_new
    post    'roles',                        to: 'team_roles#create',            as: :team_role_create
    get     'roles/:id',                    to: 'team_roles#edit',              as: :team_role_edit,    constraints: { id: /\d+/ }
    put     'roles/:id',                    to: 'team_roles#update',            as: :team_role_update,  constraints: { id: /\d+/ }
    delete  'roles/:id',                    to: 'team_roles#destroy',           as: :team_role_destroy, constraints: { id: /\d+/ }

    get     'templates',                           to: 'team_templates#index',   as: :team_template_list
    get     'templates/ticket/:ticket_type_id',    to: 'team_templates#edit',    as: :team_ticket_template_edit,
            defaults: { kind: 'ticket' }, constraints: { ticket_type_id: /\d+/ }
    put     'templates/ticket/:ticket_type_id',    to: 'team_templates#update',  as: :team_ticket_template_update,
            defaults: { kind: 'ticket' }, constraints: { ticket_type_id: /\d+/ }
    delete  'templates/ticket/:ticket_type_id',    to: 'team_templates#destroy', as: :team_ticket_template_reset,
            defaults: { kind: 'ticket' }, constraints: { ticket_type_id: /\d+/ }
    get     'templates/:kind',                     to: 'team_templates#edit',    as: :team_template_edit,
            constraints: { kind: /pull_request|repo_wiki|kb_doc/ }
    put     'templates/:kind',                     to: 'team_templates#update',  as: :team_template_update,
            constraints: { kind: /pull_request|repo_wiki|kb_doc/ }
    delete  'templates/:kind',                     to: 'team_templates#destroy', as: :team_template_reset,
            constraints: { kind: /pull_request|repo_wiki|kb_doc/ }
    get     'labels',                       to: 'team_labels#index',                 as: :team_labels
    post    'labels',                       to: 'team_labels#create',                as: :team_labels_create
    put     'labels/:id',                   to: 'team_labels#update',                as: :team_label_update,  constraints: { id: /\d+/ }
    delete  'labels/:id',                   to: 'team_labels#destroy',               as: :team_label_destroy, constraints: { id: /\d+/ }
    get     'web_hooks',                    to: 'team_web_hooks#web_hooks',          as: :team_settings_web_hooks
    post    'web_hooks',                    to: 'team_web_hooks#create_web_hook',    as: :team_settings_create_web_hook
    get     'web_hooks/:id',                to: 'team_web_hooks#web_hook',           as: :team_settings_web_hook,            constraints: { id: /\d+/ }
    patch   'web_hooks/:id',                to: 'team_web_hooks#update_web_hook',    as: :team_settings_update_web_hook,     constraints: { id: /\d+/ }
    delete  'web_hooks/:id',                to: 'team_web_hooks#destroy_web_hook',   as: :team_settings_destroy_web_hook,    constraints: { id: /\d+/ }
    post    'web_hooks/:id/test',           to: 'team_web_hooks#test_web_hook',      as: :team_settings_test_web_hook,       constraints: { id: /\d+/ }
    get     'web_hooks/:id/deliveries',     to: 'team_web_hooks#web_hook_deliveries', as: :team_settings_web_hook_deliveries, constraints: { id: /\d+/ }
    post    'web_hooks/:id/deliveries/:delivery_id/redeliver', to: 'team_web_hooks#redeliver_web_hook',
            as: :team_settings_redeliver_web_hook, constraints: { id: /\d+/, delivery_id: /\d+/ }
    put     'update',                       to: 'team_settings#update',         as: :team_settings_update
    put     'update_path',                  to: 'team_settings#update_path',    as: :team_settings_update_path
    post    'upload_avatar',                to: 'team_settings#upload_avatar',  as: :team_settings_upload_avatar
    get     'danger_zone',                  to: 'team_settings#danger_zone',    as: :team_settings_danger_zone
    post    'danger_zone/transfer',         to: 'team_settings#transfer',       as: :team_settings_transfer
    delete  'danger_zone',                  to: 'team_settings#destroy_team',   as: :team_settings_destroy
  end
end
