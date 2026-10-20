# frozen_string_literal: true

module Repos
  # Line-by-line blame of a text file at ref / path, grouped into consecutive
  # line ranges that share the commit that last changed them.
  #
  # params: ref (default branch when blank), path, highlight (Web: Rouge HTML
  # per line; API: raw text)
  class BlameService < Service::RepoBase
    # git blame walks the whole history of the file; cap the input so one
    # request can't pin a Gitaly worker
    MAX_BLAME_SIZE = 1.megabyte

    def call
      path = params[:path].to_s.delete_prefix('/')
      return error('path is required', http_status: 422) if path.blank?

      ref = params[:ref].presence || repo.default_branch
      commit = repository.commit(ref)
      return error('Branch or tag does not exist', http_status: 404) unless commit

      blob = repository.blob_at(commit.id, path)
      return error('File not found', http_status: 404) unless blob
      return error('Blame is not available for binary or LFS files', http_status: 422) if blob.lfs_pointer? || !blob.text?
      return error('File is too large to blame', http_status: 422) if blob.size > MAX_BLAME_SIZE

      blame = Blame.new(repository, commit, blob)
      groups = blame.groups(highlight: params[:highlight].present?)
      success(payload: { ref:, path:, commit:, blob:, groups:, commits: blame.commits })
    end
  end
end
