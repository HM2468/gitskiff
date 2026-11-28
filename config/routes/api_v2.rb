namespace :api do
  # format: false — repo names and refs may contain dots
  namespace :v2, defaults: { format: :json }, format: false do
    # OpenAPI document (no authentication)
    get 'openapi.json', to: 'openapi#show', as: 'openapi'

    resource :user, only: [] do
      get '/',             to: 'users#show', on: :collection, as: ''
      get 'tickets',       to: 'users#tickets'
      get 'pull_requests', to: 'users#pull_requests'
      get 'events',        to: 'users#events'
    end

    # Namespaces (the user's own + their teams) own repos and team resources
    get 'namespaces', to: 'namespaces#index', as: 'namespaces'
    scope 'namespaces/:namespace_path', constraints: { namespace_path: %r{[^/]+} }, as: 'namespace' do
      get  '/',     to: 'namespaces#show',  as: ''
      get  'repos', to: 'namespaces#repos', as: 'repos'
      post 'repos', to: 'namespaces#create_repo'
    end

    # Team content. Team configuration (types, fields, states, priorities,
    # labels) is managed in the Web team settings and exposed read-only here.
    scope 'teams/:team_namespace', constraints: { team_namespace: %r{[^/]+} }, as: 'team' do
      get    'tickets',                 to: 'teams/tickets#index',    as: 'tickets'
      post   'tickets',                 to: 'teams/tickets#create'
      get    'tickets/:ident',          to: 'teams/tickets#show',     as: 'ticket'
      patch  'tickets/:ident',          to: 'teams/tickets#update'
      delete 'tickets/:ident',          to: 'teams/tickets#destroy'
      get    'tickets/:ident/children', to: 'teams/tickets#children', as: 'ticket_children'

      get    'tickets/:ident/comments',     to: 'teams/ticket_comments#index',   as: 'ticket_comments'
      post   'tickets/:ident/comments',     to: 'teams/ticket_comments#create'
      patch  'tickets/:ident/comments/:id', to: 'teams/ticket_comments#update',  as: 'ticket_comment'
      delete 'tickets/:ident/comments/:id', to: 'teams/ticket_comments#destroy'

      get    'tickets/:ident/attachments',                to: 'teams/ticket_attachments#index',   as: 'ticket_attachments'
      post   'tickets/:ident/attachments',                to: 'teams/ticket_attachments#create'
      get    'tickets/:ident/attachments/:attachment_id', to: 'teams/ticket_attachments#show',    as: 'ticket_attachment'
      patch  'tickets/:ident/attachments/:attachment_id', to: 'teams/ticket_attachments#update'
      delete 'tickets/:ident/attachments/:attachment_id', to: 'teams/ticket_attachments#destroy'

      get 'ticket_types',      to: 'teams/ticket_meta#ticket_types',      as: 'ticket_types'
      get 'ticket_states',     to: 'teams/ticket_meta#ticket_states',     as: 'ticket_states'
      get 'ticket_priorities', to: 'teams/ticket_meta#ticket_priorities', as: 'ticket_priorities'
      get 'labels',            to: 'teams/ticket_meta#labels',            as: 'labels'

      get    'sprints',     to: 'teams/sprints#index',  as: 'sprints'
      post   'sprints',     to: 'teams/sprints#create'
      get    'sprints/:id', to: 'teams/sprints#show',   as: 'sprint'
      patch  'sprints/:id', to: 'teams/sprints#update'
      delete 'sprints/:id', to: 'teams/sprints#destroy'

      scope 'kb', as: 'kb' do
        get    'entries',     to: 'teams/kb_entries#index',  as: 'entries'
        get    'search',      to: 'teams/kb_entries#search', as: 'search'
        post   'folders',     to: 'teams/kb_folders#create', as: 'folders'
        patch  'folders/:id', to: 'teams/kb_folders#update', as: 'folder'
        delete 'folders/:id', to: 'teams/kb_folders#destroy'
        post   'docs',        to: 'teams/kb_docs#create',    as: 'docs'
        get    'docs/:id',    to: 'teams/kb_docs#show',      as: 'doc'
        patch  'docs/:id',    to: 'teams/kb_docs#update'
        delete 'docs/:id',    to: 'teams/kb_docs#destroy'

        get    'docs/:id/attachments',                to: 'teams/kb_doc_attachments#index',   as: 'doc_attachments'
        post   'docs/:id/attachments',                to: 'teams/kb_doc_attachments#create'
        get    'docs/:id/attachments/:attachment_id', to: 'teams/kb_doc_attachments#show',    as: 'doc_attachment'
        patch  'docs/:id/attachments/:attachment_id', to: 'teams/kb_doc_attachments#update'
        delete 'docs/:id/attachments/:attachment_id', to: 'teams/kb_doc_attachments#destroy'
      end
    end

    # Repo content: /namespaces/{namespace_path}/repos/{repo_path}/... Branch /
    # tag names and file paths go in the query string (or URL-encoded), never
    # as extra segments.
    scope 'namespaces/:namespace_path/repos/:repo_path',
          constraints: { namespace_path: %r{[^/]+}, repo_path: %r{[^/]+} }, as: 'repo' do
      get '/',            to: 'repos#show',           as: ''
      get 'tree',         to: 'repos#tree',           as: 'tree'
      get 'contents',     to: 'repos#contents',       as: 'contents'
      get 'blame',        to: 'repos#blame',          as: 'blame'
      get 'files/search', to: 'repos#files_search',   as: 'files_search'
      get 'logs_tree',    to: 'repos#logs_tree',      as: 'logs_tree'
      get 'commits',      to: 'repos/commits#index',  as: 'commits'
      post 'commits',     to: 'repos/commits#create'
      get 'commits/graph', to: 'repos/commits#graph', as: 'commit_graph'
      get 'commits/:sha', to: 'repos/commits#show',   as: 'commit'
      get 'compare',      to: 'repos/compare#show',   as: 'compare'
      # Read-only: member management is a repo-settings surface
      get 'members',      to: 'repos/members#index',  as: 'members'

      # Refs. One branch / tag is addressed by ?name= (names may contain
      # slashes); deleting tags and releases stays Web-only.
      get    'refs',         to: 'repos#refs',              as: 'refs'
      get    'branches',     to: 'repos/branches#index',    as: 'branches'
      post   'branches',     to: 'repos/branches#create'
      get    'branch',       to: 'repos/branches#show',     as: 'branch'
      patch  'branch',       to: 'repos/branches#update'
      delete 'branch',       to: 'repos/branches#destroy'
      get    'tags',         to: 'repos/tags#index',        as: 'tags'
      post   'tags',         to: 'repos/tags#create'
      get    'tag',          to: 'repos/tags#show',         as: 'tag'
      patch  'tag',          to: 'repos/tags#update'
      get    'releases',     to: 'repos/releases#index',    as: 'releases'
      post   'releases',     to: 'repos/releases#create'
      get    'releases/:id', to: 'repos/releases#show',     as: 'release'
      patch  'releases/:id', to: 'repos/releases#update'

      # Files attached to a release / issue (the generic attachments below are
      # Markdown media)
      get    'releases/:id/attachments',                to: 'repos/release_attachments#index',   as: 'release_attachments'
      post   'releases/:id/attachments',                to: 'repos/release_attachments#create'
      get    'releases/:id/attachments/:attachment_id', to: 'repos/release_attachments#show',    as: 'release_attachment'
      patch  'releases/:id/attachments/:attachment_id', to: 'repos/release_attachments#update'
      delete 'releases/:id/attachments/:attachment_id', to: 'repos/release_attachments#destroy'
      get    'issues/:ident/attachments',                to: 'repos/issue_attachments#index',   as: 'issue_attachments'
      post   'issues/:ident/attachments',                to: 'repos/issue_attachments#create'
      get    'issues/:ident/attachments/:attachment_id', to: 'repos/issue_attachments#show',    as: 'issue_attachment'
      patch  'issues/:ident/attachments/:attachment_id', to: 'repos/issue_attachments#update'
      delete 'issues/:ident/attachments/:attachment_id', to: 'repos/issue_attachments#destroy'

      post   'attachments',     to: 'repos/attachments#create',  as: 'attachments'
      delete 'attachments/:id', to: 'repos/attachments#destroy', as: 'attachment'

      # Merging stays Web-only
      get    'pulls',                   to: 'pull_requests#index',            as: 'pulls'
      post   'pulls',                   to: 'pull_requests#create'
      get    'pulls/:iid',              to: 'pull_requests#show',             as: 'pull'
      patch  'pulls/:iid',              to: 'pull_requests#update'
      get    'pulls/:iid/commits',      to: 'pull_requests#commits',          as: 'pull_commits'
      get    'pulls/:iid/files',        to: 'pull_requests#files',            as: 'pull_files'
      get    'pulls/:iid/comments',     to: 'pull_requests/comments#index',   as: 'pull_comments'
      post   'pulls/:iid/comments',     to: 'pull_requests/comments#create'
      patch  'pulls/:iid/comments/:id', to: 'pull_requests/comments#update',  as: 'pull_comment'
      delete 'pulls/:iid/comments/:id', to: 'pull_requests/comments#destroy'
      get    'pulls/:iid/reviews',      to: 'pull_requests/reviews#index',    as: 'pull_reviews'
      post   'pulls/:iid/reviews',      to: 'pull_requests/reviews#create'

      get    'issues',                     to: 'repos/issues#index',          as: 'issues'
      post   'issues',                     to: 'repos/issues#create'
      get    'issues/:ident',              to: 'repos/issues#show',           as: 'issue'
      patch  'issues/:ident',              to: 'repos/issues#update'
      delete 'issues/:ident',              to: 'repos/issues#destroy'
      get    'issues/:ident/comments',     to: 'repos/issue_comments#index',  as: 'issue_comments'
      post   'issues/:ident/comments',     to: 'repos/issue_comments#create'
      patch  'issues/:ident/comments/:id', to: 'repos/issue_comments#update', as: 'issue_comment'
      delete 'issues/:ident/comments/:id', to: 'repos/issue_comments#destroy'

      get    'wiki/pages',                       to: 'repos/wiki_pages#index',   as: 'wiki_pages'
      post   'wiki/pages',                       to: 'repos/wiki_pages#create'
      get    'wiki/pages/:sort_id',              to: 'repos/wiki_pages#show',    as: 'wiki_page'
      patch  'wiki/pages/:sort_id',              to: 'repos/wiki_pages#update'
      delete 'wiki/pages/:sort_id',              to: 'repos/wiki_pages#destroy'
      get    'wiki/pages/:sort_id/history',      to: 'repos/wiki_pages#history', as: 'wiki_page_history'
      get    'wiki/pages/:sort_id/history/:sha', to: 'repos/wiki_pages#version', as: 'wiki_page_version'
      get    'wiki/search',                      to: 'repos/wiki_pages#search',  as: 'wiki_search'
    end

    # Keep last: unknown paths answer the JSON not_found error
    match '*unmatched', to: 'routing_errors#show', via: :all, as: 'unmatched'
  end
end
