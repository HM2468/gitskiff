require 'sidekiq/web'

# Pre-declare all API namespace modules before routes are drawn.
# These must be at the top level (outside draw block) so compact-syntax
# requires like `module Common::Befores` can resolve the parent constant.
module Common; module Helpers; end; end
module V2; module Helpers; end; end

Gitskiff::Application.routes.draw do
  default_url_options host: Settings.gitskiff.host, protocol: Settings.gitskiff.protocol

  draw :api
  draw :auth
  draw :misc
  draw :admin
  draw :team
  draw :user
  draw :repo
end
