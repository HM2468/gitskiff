# frozen_string_literal: true

module Repos
  # Resolves the file blob at ref + path. Directories and missing paths are
  # errors (404); list directories with Repos::TreeService instead.
  #
  # Usage:
  #   result = Repos::ContentsService.new(repo, current_user, ref: 'main', path: 'README.md', raw: false).call
  #   result.payload[:blob] # => Blob; with raw: true its data is fully loaded
  class ContentsService < Service::RepoBase
    def call
      path = params[:path].to_s.delete_prefix('/')
      return error('path is required', http_status: 422) if path.blank?

      commit = repository.commit(params[:ref].presence || repo.default_branch)
      return error('Branch or tag does not exist', http_status: 404) unless commit

      blob = repository.blob_at(commit.id, path)
      return error('File not found', http_status: 404) unless blob

      blob.load_all_data! if params[:raw]
      success(payload: { blob:, commit: })
    end
  end
end
