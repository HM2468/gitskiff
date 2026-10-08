# frozen_string_literal: true

module Repos
  module Tags
    # Replaces the message of a tag: the tag is recreated on the same commit
    # (an empty message turns it into a lightweight tag).
    #
    # Returns a legacy hash payload for controller compatibility:
    #   { status: :success, tag: <GitObject::Tag> }
    #   { status: :error,   message: String, http_status: Integer }
    #
    # Usage:
    #   result = Repos::Tags::UpdateService.new(repo, current_user).call(tag_name: 'v1.0.0', message: 'Notes')
    class UpdateService < Service::RepoBase
      def call(tag_name:, message:)
        tag    = repository.find_tag(tag_name)
        commit = tag&.dereferenced_target
        return error_response(I18n.t('repos.tags.not_found'), 404) unless commit

        repository.rm_tag(tag_name, current_user)
        new_tag = repository.add_tag(tag_name, current_user, commit.id, message.to_s.strip.presence)
        return error_response(I18n.t('repos.tags.update_failed')) unless new_tag

        { status: :success, tag: new_tag }
      end

      private

      def error_response(message, http_status = 422)
        { status: :error, message:, http_status: }
      end
    end
  end
end
