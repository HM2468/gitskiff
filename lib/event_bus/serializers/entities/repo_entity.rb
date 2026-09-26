# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module RepoEntity
        extend self
        include Base

        def build(repo)
          return nil unless repo
          {
            id:                   repo.id,
            name:                 repo.name,
            path:                 repo.path,
            path_with_namespace:  repo.path_with_namespace,
            name_with_namespace:  repo.name_with_namespace,
            private:              repo.visibility_private?,
            url:                  repo_url(*repo_params(repo)),
            default_branch:       repo.default_branch,
            description:          repo.description
          }
        end
      end
    end
  end
end
