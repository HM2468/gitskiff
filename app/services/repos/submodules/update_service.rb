# frozen_string_literal: true

module Repos
  module Submodules
    # Updates a git submodule reference to a new commit SHA.
    #
    # Extends Repos::Commits::CreateService with submodule-specific
    # parameter extraction and Gitaly call delegation.
    #
    # Usage:
    #   result = Repos::Submodules::UpdateService.new(repo, current_user, params).call
    #   result.success?  # => true
    class UpdateService < Repos::Commits::CreateService
      def initialize(*args)
        super

        @branch_name    = params[:branch_name]
        @start_branch   = params[:start_branch] || @branch_name
        @commit_sha     = params[:commit_sha].presence
        @submodule      = params[:submodule].presence
        @commit_message = params[:commit_message].presence ||
                          I18n.t('repos.submodules.default_commit_message',
                                  submodule: @submodule, sha: @commit_sha)
        @action         = params[:action].presence || :create
        @path           = params[:path]
        @url            = params[:url]
      end

      def call
        super
      rescue StandardError => ex
        error(ex.message)
      end

      private

      def validate!
        raise_validation_error I18n.t('repos.submodules.errors.empty_repo') if repository.empty?
        super
      end

      def create_commit!
        repository.update_submodule(
          current_user, @submodule,
          commit_sha:           @commit_sha,
          message:              @commit_message,
          branch:               @branch_name,
          url:                  @url,
          path:                 @path,
          action:               @action,
          validate_push_config: params[:validate_push_config],
          remote_ip:            params[:remote_ip]
        )
      rescue ArgumentError, TypeError
        raise_validation_error I18n.t('repos.submodules.errors.invalid_params')
      end
    end
  end
end
