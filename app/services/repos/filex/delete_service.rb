# frozen_string_literal: true

module Repos
  module Filex
    # Deletes a single file from the repository.
    #
    # Usage:
    #   Repos::Filex::DeleteService.new(repo, current_user, params).call
    class DeleteService < Service::RepoBase
      private

      def create_commit!
        repository.delete_file(
          current_user, @file_path,
          message:              @commit_message,
          ref_name:             Gitskiff::Git::BRANCH_REF_PREFIX + @branch_name,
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
        raise_validation_error I18n.t('repos.filex.errors.readonly_path', path: @file_path)           if repo.path_readonly?(@branch_name, @file_path)
      end
    end
  end
end
