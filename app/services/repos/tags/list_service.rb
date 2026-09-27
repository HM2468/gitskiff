# frozen_string_literal: true

module Repos
  module Tags
    # Repository tags (newest first), optionally filtered by a name substring.
    #
    # Usage:
    #   result = Repos::Tags::ListService.new(repo, current_user, search: 'v1').call
    #   result.payload[:tags] # => Array<GitObject::Tag>
    class ListService < Service::RepoBase
      def call
        tags   = repository.tags
        search = params[:search].presence
        tags   = tags.select { |t| t.name.include?(search) } if search

        success(payload: { tags: })
      end
    end
  end
end
