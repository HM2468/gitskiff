# Team management — /teams/*

scope 'teams' do
  get  'new',            to: 'teams#new',            as: :new_teams
  post '/',              to: 'teams#create',          as: :teams
  get  'possible_names', to: 'teams#possible_names',  as: :possible_names_teams
end

scope ':namespace', constraints: Gitskiff::NsPathConstraint::TEAM do
  # Team tickets
  get    'tickets/new',                to: 'teams/tickets#new',                  as: :new_team_tickets
  post   'tickets',                    to: 'teams/tickets#create',               as: :team_tickets
  put    'tickets/:id/recover',        to: 'teams/tickets#recover',              as: :recover_team_ticket, constraints: { id: /\d+/ }
  delete 'tickets/:id/recycle_bin',    to: 'teams/tickets#move_to_recycle_bin',  as: :team_ticket_recycle_bin, constraints: { id: /\d+/ }
  delete 'tickets/:id',                to: 'teams/tickets#destroy',              as: :team_ticket, constraints: { id: /\d+/ }
  put    'tickets/:id',                to: 'teams/tickets#update',               as: :team_ticket_update, constraints: { id: /\d+/ }
  put    'tickets/:id/assignee',       to: 'teams/tickets#update_assignee',      as: :team_ticket_update_assignee, constraints: { id: /\d+/ }
  put    'tickets/:id/collaborators',  to: 'teams/tickets#update_collaborators', as: :team_ticket_update_collaborators, constraints: { id: /\d+/ }
  put    'tickets/:id/repo',           to: 'teams/tickets#update_repo',           as: :team_ticket_update_repo, constraints: { id: /\d+/ }
  get    'tickets/:id',                to: 'teams/tickets#show',                 as: :team_ticket_show, constraints: { id: /\d+/ }
  get    'tickets/:id/children',       to: 'teams/tickets#children',             as: :team_ticket_children, constraints: { id: /\d+/ }
  scope 'tickets/:id', controller: 'teams/ticket_discussions', as: :team_ticket, constraints: { id: /\d+/ } do
    concerns :discussable
  end

  # Team knowledge base — /:team/kb/*
  scope 'kb' do
    get    '/',                    to: 'teams/knowledge_bases#index',       as: :team_home_knowledge_base
    get    'entries/:id/children', to: 'teams/knowledge_bases#children',      as: :team_kb_entry_children, constraints: { id: /\d+/ }
    post   'folders',              to: 'teams/knowledge_bases#create_folder', as: :team_kb_folders
    post   'spaces',               to: 'teams/knowledge_bases#create_space',  as: :team_kb_spaces
    patch  'entries/:id',          to: 'teams/knowledge_bases#update_entry',  as: :team_kb_entry,          constraints: { id: /\d+/ }
    patch  'entries/:id/move',     to: 'teams/knowledge_bases#move_entry',    as: :move_team_kb_entry,     constraints: { id: /\d+/ }
    put    'entries/:id/restore',  to: 'teams/knowledge_bases#restore_entry', as: :restore_team_kb_entry,  constraints: { id: /\d+/ }
    delete 'entries/:id/purge',    to: 'teams/knowledge_bases#purge_entry',   as: :purge_team_kb_entry,    constraints: { id: /\d+/ }
    delete 'entries/:id',          to: 'teams/knowledge_bases#destroy_entry', constraints: { id: /\d+/ }
    get    'search',               to: 'teams/knowledge_bases#search',        as: :team_kb_search
    get    'docs/:id',             to: 'teams/knowledge_bases#show_doc',      as: :team_kb_doc,            constraints: { id: /\d+/ }
    get    'docs/:id/edit',        to: 'teams/knowledge_bases#edit_doc',      as: :edit_team_kb_doc,       constraints: { id: /\d+/ }
    put    'docs/:id',             to: 'teams/knowledge_bases#update_doc',    constraints: { id: /\d+/ }
    scope 'docs/:id', controller: 'teams/kb_doc_discussions', as: :team_kb_doc, constraints: { id: /\d+/ } do
      concerns :discussable
    end
  end

  # Team sprints
  get    'sprints/planning',     to: 'teams/sprints#planning',     as: :team_sprints_planning
  patch  'sprints/move_tickets', to: 'teams/sprints#move_tickets', as: :move_tickets_team_sprints
  get    'sprints/new',          to: 'teams/sprints#new',          as: :new_team_sprint
  post   'sprints',              to: 'teams/sprints#create',       as: :team_sprints
  post   'sprints/:id/start',    to: 'teams/sprints#start',        as: :start_team_sprint,    constraints: { id: /\d+/ }
  post   'sprints/:id/complete', to: 'teams/sprints#complete',     as: :complete_team_sprint, constraints: { id: /\d+/ }
  post   'sprints/:id/reopen',   to: 'teams/sprints#reopen',       as: :reopen_team_sprint,   constraints: { id: /\d+/ }
  get    'sprints/:id',          to: 'teams/sprints#show',         as: :team_sprint,          constraints: { id: /\d+/ }
  patch  'sprints/:id',          to: 'teams/sprints#update',       as: :team_sprint_update,   constraints: { id: /\d+/ }
  delete 'sprints/:id',          to: 'teams/sprints#destroy',      as: :delete_team_sprint,   constraints: { id: /\d+/ }

  get 'activities', to: 'teams/home#index', as: :team_home

  get    'activities/code_activity',        to: 'teams/home#legacy_code_activity'
  get    'pull_requests',        to: 'teams/home#pull_requests',        as: :team_home_pull_requests
  get    'sprint_tickets',       to: 'teams/home#sprint_tickets',       as: :team_home_sprint_tickets
  patch  'sprint_tickets/:id/phase', to: 'teams/home#change_sprint_ticket_phase', as: :team_home_sprint_ticket_phase,
        constraints: { id: /\d+/ }
  get    'trends',               to: 'teams/home#trends',               as: :team_home_trends
  get    'repos',                to: 'teams/repositories#index',        as: :team_home_repos
  get    'tickets',              to: 'teams/tickets#index',             as: :team_home_tickets
  get    'sprints',              to: 'teams/sprints#index',             as: :team_home_sprints
  get    'members',              to: 'teams/members#index',             as: :team_home_members
  get    'members/candidates',   to: 'teams/members#candidates',        as: :team_member_candidates
  post   'members',              to: 'teams/members#create',            as: :team_members_create
  patch  'members/:id/role',     to: 'teams/members#update_role',       as: :team_member_role,     constraints: { id: /\d+/ }
  patch  'members/:id/remark',   to: 'teams/members#update_remark',     as: :team_member_remark,   constraints: { id: /\d+/ }
  post   'members/:id/block',    to: 'teams/members#block',             as: :team_member_block,    constraints: { id: /\d+/ }
  post   'members/:id/activate', to: 'teams/members#activate',          as: :team_member_activate, constraints: { id: /\d+/ }
  delete 'members/:id',          to: 'teams/members#destroy',           as: :team_member_destroy,  constraints: { id: /\d+/ }

  # Team settings — /:team/settings/*
  scope 'settings' do
    get   'cicd',                                 to: 'teams/cicd#index',          as: :team_cicd
    get   'cicd/integrations/new',                to: 'teams/cicd#new',            as: :team_cicd_new
    post  'cicd/integrations',                    to: 'teams/cicd#create',         as: :team_cicd_create
    get   'cicd/integrations/:id/edit',           to: 'teams/cicd#edit',           as: :team_cicd_edit, constraints: { id: /\d+/ }
    patch 'cicd/integrations/:id',                to: 'teams/cicd#update',         as: :team_cicd_update, constraints: { id: /\d+/ }
    post  'cicd/integrations/:id/test',           to: 'teams/cicd#send_test',      as: :team_cicd_test, constraints: { id: /\d+/ }
    get   'cicd/integrations/:id/repositories',   to: 'teams/cicd_repositories#index', as: :team_cicd_repositories, constraints: { id: /\d+/ }
    get   'cicd/integrations/:id/deliveries',     to: 'teams/cicd#deliveries',     as: :team_cicd_deliveries, constraints: { id: /\d+/ }
    post  'cicd/integrations/:id/deliveries/:event_id/redeliver', to: 'teams/cicd#redeliver',
          as: :team_cicd_redeliver, constraints: { id: /\d+/, event_id: /\d+/ }
    get     '/',                            to: 'teams/settings#general',        as: :team_settings
    get     'ticket_priority',              to: 'teams/ticket_priorities#index',      as: :team_ticket_priority_list
    post    'ticket_priority',              to: 'teams/ticket_priorities#create',     as: :team_ticket_priority_create
    put     'ticket_priority/:set_id',      to: 'teams/ticket_priorities#update',     as: :team_ticket_priority_update
    delete  'ticket_priority/:set_id',      to: 'teams/ticket_priorities#destroy',    as: :team_ticket_priority_destroy
    get     'ticket_state',                 to: 'teams/ticket_states#index',          as: :team_ticket_state_list
    post    'ticket_state',                 to: 'teams/ticket_states#create',         as: :team_ticket_state_create
    put     'ticket_state/:set_id/toggle',  to: 'teams/ticket_states#toggle',         as: :team_ticket_state_toggle
    put     'ticket_state/:set_id',         to: 'teams/ticket_states#update',         as: :team_ticket_state_update
    delete  'ticket_state/:set_id',         to: 'teams/ticket_states#destroy',        as: :team_ticket_state_destroy
    get     'ticket_type',                  to: 'teams/ticket_types#index',           as: :team_ticket_type_list
    post    'ticket_type',                  to: 'teams/ticket_types#create',          as: :team_ticket_type_create
    put     'ticket_type/:type_id',         to: 'teams/ticket_types#update',          as: :team_ticket_type_update
    delete  'ticket_type/:type_id',         to: 'teams/ticket_types#destroy',         as: :team_ticket_type_destroy
    get     'roles',                        to: 'teams/roles#index',             as: :team_role_list
    get     'roles/new',                    to: 'teams/roles#new',               as: :team_role_new
    post    'roles',                        to: 'teams/roles#create',            as: :team_role_create
    get     'roles/:id',                    to: 'teams/roles#edit',              as: :team_role_edit,    constraints: { id: /\d+/ }
    put     'roles/:id',                    to: 'teams/roles#update',            as: :team_role_update,  constraints: { id: /\d+/ }
    delete  'roles/:id',                    to: 'teams/roles#destroy',           as: :team_role_destroy, constraints: { id: /\d+/ }

    get     'templates',                           to: 'teams/templates#index',   as: :team_template_list
    get     'templates/ticket/:ticket_type_id',    to: 'teams/templates#edit',    as: :team_ticket_template_edit,
            defaults: { kind: 'ticket' }, constraints: { ticket_type_id: /\d+/ }
    put     'templates/ticket/:ticket_type_id',    to: 'teams/templates#update',  as: :team_ticket_template_update,
            defaults: { kind: 'ticket' }, constraints: { ticket_type_id: /\d+/ }
    delete  'templates/ticket/:ticket_type_id',    to: 'teams/templates#destroy', as: :team_ticket_template_reset,
            defaults: { kind: 'ticket' }, constraints: { ticket_type_id: /\d+/ }
    get     'templates/:kind',                     to: 'teams/templates#edit',    as: :team_template_edit,
            constraints: { kind: /pull_request|kb_doc/ }
    put     'templates/:kind',                     to: 'teams/templates#update',  as: :team_template_update,
            constraints: { kind: /pull_request|kb_doc/ }
    delete  'templates/:kind',                     to: 'teams/templates#destroy', as: :team_template_reset,
            constraints: { kind: /pull_request|kb_doc/ }
    get     'labels',                       to: 'teams/labels#index',                 as: :team_labels
    post    'labels',                       to: 'teams/labels#create',                as: :team_labels_create
    put     'labels/:id',                   to: 'teams/labels#update',                as: :team_label_update,  constraints: { id: /\d+/ }
    delete  'labels/:id',                   to: 'teams/labels#destroy',               as: :team_label_destroy, constraints: { id: /\d+/ }
    get     'web_hooks',                    to: 'teams/web_hooks#web_hooks',          as: :team_settings_web_hooks
    post    'web_hooks',                    to: 'teams/web_hooks#create_web_hook',    as: :team_settings_create_web_hook
    get     'web_hooks/:id',                to: 'teams/web_hooks#web_hook',           as: :team_settings_web_hook,            constraints: { id: /\d+/ }
    patch   'web_hooks/:id',                to: 'teams/web_hooks#update_web_hook',    as: :team_settings_update_web_hook,     constraints: { id: /\d+/ }
    delete  'web_hooks/:id',                to: 'teams/web_hooks#destroy_web_hook',   as: :team_settings_destroy_web_hook,    constraints: { id: /\d+/ }
    post    'web_hooks/:id/test',           to: 'teams/web_hooks#test_web_hook',      as: :team_settings_test_web_hook,       constraints: { id: /\d+/ }
    get     'web_hooks/:id/deliveries',     to: 'teams/web_hooks#web_hook_deliveries', as: :team_settings_web_hook_deliveries, constraints: { id: /\d+/ }
    post    'web_hooks/:id/deliveries/:delivery_id/redeliver', to: 'teams/web_hooks#redeliver_web_hook',
            as: :team_settings_redeliver_web_hook, constraints: { id: /\d+/, delivery_id: /\d+/ }
    put     'update',                       to: 'teams/settings#update',         as: :team_settings_update
    put     'update_path',                  to: 'teams/settings#update_path',    as: :team_settings_update_path
    post    'upload_avatar',                to: 'teams/settings#upload_avatar',  as: :team_settings_upload_avatar
    get     'danger_zone',                  to: 'teams/settings#danger_zone',    as: :team_settings_danger_zone
    post    'danger_zone/transfer',         to: 'teams/settings#transfer',       as: :team_settings_transfer
    delete  'danger_zone',                  to: 'teams/settings#destroy_team',   as: :team_settings_destroy
  end
end
