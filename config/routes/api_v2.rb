namespace :api do
  namespace :v2 do
    get  'ticket_priority_presets', to: 'ticket_preset_meta#priority_presets'
    get  'ticket_state_presets',    to: 'ticket_preset_meta#state_presets'

    resources :teams, only: [] do
      get    'ticket_priorities',         to: 'ticket_priorities#index'
      put    'priority_preset',           to: 'ticket_priorities#update_preset'
      post   'ticket_priorities',         to: 'ticket_priorities#create'
      put    'ticket_priorities/:level',  to: 'ticket_priorities#update',  as: 'ticket_priority'
      delete 'ticket_priorities/:level',  to: 'ticket_priorities#destroy'

      get    'ticket_states',             to: 'ticket_states#index'
      put    'state_preset',              to: 'ticket_states#update_preset'
      post   'ticket_states',             to: 'ticket_states#create'
      put    'ticket_states/:id',         to: 'ticket_states#update',      as: 'ticket_state'
      delete 'ticket_states/:id',         to: 'ticket_states#destroy'
    end

    resource :user, only: [] do
      get '/',            to: 'users#show',         on: :collection, as: ''
      get 'teams',        to: 'users#teams'
      get 'repos',        to: 'users#repos'
      get 'tickets',      to: 'users#tickets'
      get 'pull_requests', to: 'users#pull_requests'
      get 'events',       to: 'users#events'
    end

    scope '/repos/*repo_path' do
      get  'summary',                 to: 'repos#summary',   as: 'repo_summary'
      get  'tree/*ref_and_path',      to: 'repos#tree',      as: 'repo_tree'
      get  'logs_tree/*ref_and_path', to: 'repos#logs_tree', as: 'repo_logs_tree'

      post   'attach_files/upload_image',   to: 'attach_files#upload_image',  as: 'repo_attach_files_upload_image'
      delete 'attach_files/:id',            to: 'attach_files#destroy',       as: 'repo_attach_file'

      post 'wiki/init',               to: 'wikis#init',      as: 'repo_wiki_init'
      get  'wiki/pages',              to: 'wikis#pages',     as: 'repo_wiki_pages'
      get  'wiki/page',               to: 'wikis#page',      as: 'repo_wiki_page'
      post 'wiki/pages',              to: 'wikis#create'
      put  'wiki/pages/:sort_id',     to: 'wikis#update',    as: 'repo_wiki_update'
      delete 'wiki/pages/:sort_id',   to: 'wikis#delete',    as: 'repo_wiki_delete'
    end
  end
end
