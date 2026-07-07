# frozen_string_literal: true

module Repos
  module Settings
    class UpdateArchiveService < Service::RepoBase
      def call
        archived = ActiveModel::Type::Boolean.new.cast(params[:archived])
        return success if repo.archived == archived

        repo.update!(archived:)
        code = archived ? OperateLogs::ActionCode::REPO_ARCHIVE : OperateLogs::ActionCode::REPO_UNARCHIVE
        OperateLogs::Writers.record(repo, user: current_user, action: code)
        success
      rescue => e
        error(e.message)
      end
    end
  end
end
