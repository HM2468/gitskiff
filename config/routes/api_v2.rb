namespace :api do
  namespace :v2 do
    get  'ticket_priority_presets', to: 'ticket_preset_meta#priority_presets'
    get  'ticket_state_presets',    to: 'ticket_preset_meta#state_presets'

    # Read-only: team configuration (priorities, states, presets) is managed in
    # the Web team settings and is not exposed through the API
    resources :teams, only: [] do
      get 'ticket_priorities', to: 'ticket_priorities#index'
      get 'ticket_states',     to: 'ticket_states#index'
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
      # Read-only: member management is a repo-settings surface
      get 'members', to: 'repo_members#index', as: 'repo_members'

      get  'summary',                 to: 'repos#summary',   as: 'repo_summary'
      get  'tree/*ref_and_path',      to: 'repos#tree',      as: 'repo_tree'
      get  'logs_tree/*ref_and_path', to: 'repos#logs_tree', as: 'repo_logs_tree'

      post   'attach_files/upload_image',   to: 'attach_files#upload_image',  as: 'repo_attach_files_upload_image'
      delete 'attach_files/:id',            to: 'attach_files#destroy',       as: 'repo_attach_file'
    end
  end
end
