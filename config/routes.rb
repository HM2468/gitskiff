require 'sidekiq/web'

# Pre-declare all API namespace modules before routes are drawn.
# These must be at the top level (outside draw block) so compact-syntax
# requires like `module Common::Befores` can resolve the parent constant.
module Common; module Helpers; end; end
module TeamV1
  module Helpers; end
  module Entities
    module Basic; end; module Blobs; end; module Tickets; end
    module MeasureBoards; end; module MigrateTickets; end; module Policies; end
    module Repos; end; module PrReviewRules; end; module Statistics; end
    module StatsMetrics; end; module Workflow; end
    module CustomField; end; module Automation; end
  end
end
module V2; module Helpers; end; end
module V3
  module Helpers; end
  module Entities
    module Basic; end; module Blobs; end; module Contents; end
    module Events; end; module Tickets; end
    module MeasureBoards; end; module MigrateTickets; end; module Policies; end
    module Repos; end; module PrReviewRules; end; module Statistics; end
  end
end
module V4
  module Helpers; end
  module Entities
    module Basic; end; module Blobs; end; module Contents; end
    module Events; end; module Group; end; module Tickets; end
    module MeasureBoards; end; module MigrateTickets; end; module Policies; end
    module Repos; end; module PrReviewRules; end; module Statistics; end
  end
end

Gitskiff::Application.routes.draw do
  default_url_options host: Settings.gitskiff.host, protocol: Settings.gitskiff.protocol

  draw :api
  draw :auth
  draw :misc
  draw :team
  draw :profile
  draw :notification
  draw :user
  draw :admin
  draw :repo
end
