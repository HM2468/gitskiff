require 'sidekiq/web'

# Pre-declare all API namespace modules before routes are drawn.
# These must be at the top level (outside draw block) so compact-syntax
# requires like `module Common::Befores` can resolve the parent constant.
module Common; module Helpers; end; end
module V2; module Helpers; end; end

Gitskiff::Application.routes.draw do
  default_url_options host: Settings.gitskiff.host, protocol: Settings.gitskiff.protocol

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
  end

  draw :api_v2
  draw :api_internal
  draw :auth

  authenticated :user do
    root to: redirect(status: 302) { |_, request|
      "/#{request.env['warden'].user(:user).username}/home"
    }, as: :authenticated_root
  end

  draw :misc
  draw :admin
  draw :team
  draw :user
  draw :repo
end
