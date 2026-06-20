# frozen_string_literal: true

module GitalyClient
  module Util
    class << self
      def repository(repository_storage, relative_path, _gl_repository = nil, _gl_repo_path = nil)
        Gitaly::Repository.new(
          storage_name: repository_storage,
          relative_path: relative_path + '.git'
        )
      end

      def git_repository(gitaly_repository)
        Gitskiff::Git::Repository.new(
          gitaly_repository.storage_name,
          gitaly_repository.relative_path.gsub(/\.git$/, '')
        )
      end
    end
  end
end
