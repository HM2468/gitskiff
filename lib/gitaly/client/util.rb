# frozen_string_literal: true

module Gitaly
  module Client
    module Util
      class << self
        def repository(repository_storage, relative_path, gl_repository = nil, gl_repo_path = nil)
          Gitaly::Repository.new(
            storage_name: repository_storage,
            relative_path: relative_path + '.git',
            gl_repository: gl_repository.to_s,
            gl_project_path: gl_repo_path.to_s
          )
        end

        def git_repository(gitaly_repository)
          GitObject::Repository.new(
            gitaly_repository.storage_name,
            gitaly_repository.relative_path.gsub(/\.git$/, '')
          )
        end
      end
    end
  end
end
