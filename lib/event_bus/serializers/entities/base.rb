# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module Base
        include Gitskiff::Routes.url_helpers

        def team_param(team) = team.complete_path.presence || team.path

        def repo_params(repo) = [ repo.namespace.path, repo.path ]

        def ticket_url(ticket, **opts)
          if ticket.team_scoped?
            team_ticket_show_url(team_param(ticket.team), ticket.id, **opts)
          else
            repo_issue_url(*repo_params(ticket.repo), ticket.id, **opts)
          end
        end

        def pull_request_url(pr, **opts)
          repo_pull_request_url(*repo_params(pr.repo), iid: pr.iid, **opts)
        end

        def default_url_options
          @_default_url_options ||= {
            host:     Gitskiff.config.gitskiff.host,
            protocol: Gitskiff.config.gitskiff.protocol
          }
        end
      end
    end
  end
end
