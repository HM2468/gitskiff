require 'sidekiq/web'

# Pre-declare all API namespace modules before routes are drawn.
# These must be at the top level (outside draw block) so compact-syntax
# requires like `module Common::Befores` can resolve the parent constant.
module Common; module Helpers; end; end
module V2; module Helpers; end; end

Gitskiff::Application.routes.draw do
  # Generated URLs follow the single-source external base URL (config/settings.rb);
  # the port is only carried over for non-standard ports (e.g. GITSKIFF_HOST=host:8080)
  route_url_options = { host: Settings.gitskiff.host, protocol: Settings.gitskiff.protocol }
  route_url_options[:port] = Settings.gitskiff.port if Settings.gitskiff.non_standard_port
  default_url_options(**route_url_options)

  # Activities / comments / attachments panel of a ticket, issue or KB doc.
  # Mounted inside a `scope '<subject>/:id', controller:, as:` block.
  concern :discussable do
    get    'activities',                action: :activities,         as: :activities
    get    'comments',                  action: :comments,           as: :comments
    post   'comments',                  action: :create_comment
    get    'comments/:comment_id',      action: :show_comment,       as: :comment,      constraints: { comment_id: /\d+/ }
    get    'comments/:comment_id/edit', action: :edit_comment,       as: :edit_comment, constraints: { comment_id: /\d+/ }
    patch  'comments/:comment_id',      action: :update_comment,                        constraints: { comment_id: /\d+/ }
    delete 'comments/:comment_id',      action: :destroy_comment,                       constraints: { comment_id: /\d+/ }
    get    'attachments',               action: :attachments,        as: :attachments
    post   'attachments',               action: :create_attachment
    delete 'attachments/:attachment_id', action: :destroy_attachment, as: :attachment,  constraints: { attachment_id: /\d+/ }
    get    'mention_candidates',        action: :mention_candidates, as: :mention_candidates
  end

  draw :api_v2
  draw :api_v1
  draw :auth

  authenticated :user do
    root to: redirect(status: 302) { |_, request|
      "/#{request.env['warden'].user(:user).username}/workspaces"
    }, as: :authenticated_root
  end

  draw :misc
  draw :admin
  draw :team
  draw :user
  draw :repo
end
