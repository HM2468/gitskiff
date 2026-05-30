# frozen_string_literal: true

module Repos
  module Tags
    # Creates an annotated or lightweight git tag.
    #
    # Returns a legacy hash payload for controller compatibility:
    #   { status: :success, tag: <Gitaly::Tag> }
    #   { status: :error,   message: String }
    #
    # Usage:
    #   result = Repos::Tags::CreateService.new(repo, current_user).call(
    #     tag_name: 'v1.0.0', target: 'main', message: 'Release v1.0.0'
    #   )
    class CreateService < Service::RepoBase
      def call(tag_name:, target:, message: nil)
        validate_tag_name!(tag_name)

        commit = repository.commit(target)
        return error_response(I18n.t('repos.tags.errors.target_not_found')) if target.blank? || commit.blank?

        new_tag = repository.add_tag(tag_name, current_user, commit.id, message&.strip)
        return error_response(I18n.t('repos.tags.errors.create_failed')) unless new_tag

        Event.create_ref_event(repo, current_user, new_tag, 'add', 'refs/tags')
        { status: :success, tag: new_tag }
      rescue => ex
        error_response(I18n.t('repos.tags.errors.invalid_name'))
      end

      private

      def validate_tag_name!(name)
        raise Service::ValidationError, I18n.t('repos.tags.errors.invalid_name')           unless Gitskiff::GitRefValidator.validate(name)
        raise Service::ConflictError, I18n.t('repos.tags.errors.already_exists')           if repository.tag_exists?(name)
      end

      def error_response(message)
        { status: :error, message: }
      end
    end
  end
end
