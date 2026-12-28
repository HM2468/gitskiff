# API v1: the machine API. Never accepts PATs, OAuth tokens or sessions; see
# docs/api/api_design.md. The public API is v2 (api_v2.rb).
namespace :api do
  namespace :v1 do
    # Service-to-service, HMAC signed: git-gate, git-hook, gitaly, mcp
    namespace :internal do
      post 'authorize/access',                 to: 'authorize#access'
      post 'authorize/raw',                    to: 'authorize#raw'
      post 'authorize/hook',                   to: 'authorize#hook'
      post 'authorize/hkupdate',               to: 'authorize#hkupdate'
      post 'authorize/subversion',             to: 'authorize#subversion'
      post 'authorize/user_can_push_branches', to: 'authorize#user_can_push_branches'

      # MCP service (golang/mcp): RFC 7662 token introspection, and the
      # exchange of an MCP-audience token for a short-lived API v2 token
      post 'oauth/introspect',                 to: 'oauth#introspect'
      post 'oauth/exchange',                   to: 'oauth#exchange'

      post 'check-blob-block',                 to: 'hooks#check_blob_block'

      # Called by gitaly's hook manager (GitLabHookManager) on every ref
      # update — both real pushes (via gitaly-hooks) and web operations
      # (merge / revert / online edit via UpdaterWithHooks).
      post 'allowed',                          to: 'gitaly#allowed'
      post 'pre_receive',                      to: 'gitaly#pre_receive'
      post 'post_receive',                     to: 'gitaly#post_receive'

      get    'route/*owner/:repo',             to: 'routes#show',         as: 'route'
      get    'subversion/route/*owner/:repo',  to: 'routes#subversion',   as: 'subversion_route'

      get    'validate/users/:user_id',        to: 'misc#validate_user',  as: 'validate_user'
      get    'check',                          to: 'misc#check'
      post   'codes',                          to: 'misc#codes'

      get    'verbose',                        to: 'keys#verbose'
      get    'authorized_keys',                to: 'keys#authorized_keys'
      get    'discover',                       to: 'keys#discover'
      post   'discover_key',                   to: 'keys#discover_key'
    end

    # Inbound webhooks of external systems, each with its own credential
    namespace :hooks do
      # One trigger's callbacks, authenticated by its callback token
      post 'cicd/runs/:id', to: 'cicd_runs#create', as: 'cicd_run', constraints: { id: /\d+/ }
    end
  end
end
