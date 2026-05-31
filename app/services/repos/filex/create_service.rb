# frozen_string_literal: true

module Repos
  module Filex
    # Creates a new file in the repository at the specified path.
    #
    # Usage:
    #   Repos::Filex::CreateService.new(repo, current_user, params).call
    class CreateService < Service::RepoBase
      private

      def create_commit!
        repository.create_file(
          current_user, @file_path, @file_content,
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
        validate_file_path!
        super
        raise_validation_error I18n.t('repos.filex.errors.readonly_path', path: @file_path)           if readonly?(@file_path)
      end
    end
  end
end
