# frozen_string_literal: true

module Repos
  module Tags
    # Creates an annotated or lightweight git tag.
    #
    # Returns a legacy hash payload for controller compatibility:
    #   { status: :success, tag: <Gitaly::Tag> }
    #   { status: :error,   message: String, http_status: Integer }
    #
    # Usage:
    #   result = Repos::Tags::CreateService.new(repo, current_user).call(
    #     tag_name: 'v1.0.0', target: 'main', message: 'Release v1.0.0'
    #   )
    class CreateService < Service::RepoBase
      def call(tag_name:, target:, message: nil)
        validate_tag_name!(tag_name)

        commit = repository.commit(target)
        return error_response(I18n.t('repos.tags.errors.target_not_found'), 404) if target.blank? || commit.blank?

        new_tag = repository.add_tag(tag_name, current_user, commit.id, message&.strip)
        return error_response(I18n.t('repos.tags.errors.create_failed')) unless new_tag

        Event.create_ref_event(repo, current_user, new_tag, 'add', 'refs/tags')
        { status: :success, tag: new_tag }
      rescue Service::Error => ex
        error_response(ex.message, ex.http_status)
      rescue => ex
        error_response(I18n.t('repos.tags.errors.invalid_name'))
      end

      private

      def validate_tag_name!(name)
        raise Service::ValidationError, I18n.t('repos.tags.errors.invalid_name')           unless GitObject::RefValidator.validate(name)
        raise Service::ConflictError, I18n.t('repos.tags.errors.already_exists')           if repository.tag_exists?(name)
      end

      def error_response(message, http_status = 422)
        { status: :error, message:, http_status: }
      end
    end
  end
end
