# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module Base
        include Gitskiff::Routes.url_helpers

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
