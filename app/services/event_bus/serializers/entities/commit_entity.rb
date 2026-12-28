# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module CommitEntity
        extend self
        include Base

        def build(repo, commit)
          return nil unless commit
          {
            id:        commit.id,
            message:   commit.message,
            timestamp: commit.committed_date&.iso8601,
            url:       repo_commit_url(*repo_params(repo), commit.id),
            author:    {
              name:  commit.author_name,
              email: commit.author_email
            }
          }
        rescue
          nil
        end
      end
    end
  end
end
