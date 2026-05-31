# frozen_string_literal: true

module Repos
  module Files
    # Returns the raw blob object for a given path and ref.
    #
    # Usage:
    #   result = Repos::Files::BlobService.new(repo, current_user, path_with_ref).call
    #   result[:status] == :success
    #   result[:data]   # => Gitaly blob object
    class BlobService < Service::RepoBase
      include ExtractsPath

      def initialize(repo, current_user, path_with_ref, options = {})
        super(repo, current_user, options)
        @path_with_ref = path_with_ref
      end

      def call
        validate!

        branch_name, path = extract_ref(@path_with_ref)
        branch = repository.find_branch(branch_name)
        raise Service::NotFoundError, I18n.t('repos.files.errors.branch_not_found') unless branch

        blob = repository.blob_at(branch.target, path)
        raise Service::NotFoundError, I18n.t('repos.files.errors.file_not_found') unless blob

        { status: :success, data: blob }
      rescue Service::Error => ex
        { status: :error, http_status: ex.http_status, message: ex.message }
      rescue => ex
        { status: :error, http_status: 400, message: ex.message }
      end
    end
  end
end
