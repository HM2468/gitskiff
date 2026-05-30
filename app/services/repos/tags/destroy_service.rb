# frozen_string_literal: true

module Repos
  module Tags
    # Deletes a git tag and its associated release record.
    #
    # Returns a legacy hash payload for controller compatibility:
    #   { status: :success }
    #   { status: :error, message: String }
    #
    # Usage:
    #   result = Repos::Tags::DestroyService.new(repo, current_user).call(tag_name: 'v1.0.0')
    class DestroyService < Service::RepoBase
      def call(tag_name:)
        tag = repository.find_tag(tag_name)
        return error_response(I18n.t('repos.tags.errors.not_found')) unless tag

        repository.rm_tag(tag.name, current_user)
        Event.create_ref_event(repo, current_user, tag, 'rm', 'refs/tags')
        repo.releases.where(tag_version: tag.name).destroy_all
        { status: :success }
      end

      private

      def error_response(message)
        { status: :error, message: }
      end
    end
  end
end
