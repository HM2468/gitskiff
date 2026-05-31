# frozen_string_literal: true

module Repos
  module Filex
    # Updates an existing file in the repository (optionally renames it).
    #
    # Usage:
    #   Repos::Filex::UpdateService.new(repo, current_user, params).call
    class UpdateService < Service::RepoBase
      private

      def create_commit!
        repository.update_file(
          current_user, @file_path, @file_content,
          message:              @commit_message,
          ref_name:             Gitskiff::Git::BRANCH_REF_PREFIX + @branch_name,
          previous_path:        @previous_path,
          author_email:         @author_email,
          author_name:          @author_name,
          start_repo:           @start_repo,
          start_branch_name:    @start_branch,
          validate_push_config: params[:validate_push_config],
          remote_ip:            params[:remote_ip]
        )
      end

      def validate!
        super
        raise_validation_error I18n.t('repos.filex.errors.readonly_path', path: @file_path)           if readonly?(@file_path, @previous_path)
        raise_validation_error I18n.t('repos.filex.errors.stale_content')           if stale?(@previous_path || @file_path, @last_commit_sha)
      end
    end
  end
end
