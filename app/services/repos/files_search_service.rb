# frozen_string_literal: true

module Repos
  # Finds files and directories whose path matches a query (case-insensitive
  # substring). Exact basename matches rank first, then basename matches, then
  # matches elsewhere in the path.
  #
  # Usage:
  #   result = Repos::FilesSearchService.new(repo, current_user, ref: 'main', q: 'readme').call
  #   result.payload[:files] # => [{ path:, blob_id:, type: }]
  class FilesSearchService < Service::RepoBase
    LIMIT = PAGE_SIZE_XL

    def call
      query = params[:q].to_s.strip
      return success(payload: { files: [] }) if query.blank? || repo.empty_repo?

      ref     = params[:ref].presence || repo.default_branch
      pattern = Regexp.new(Regexp.escape(query), Regexp::IGNORECASE)
      entries = repository.raw_repository.ls_tree(ref, recursive: true, trees: true)
                          .select { |e| e.path.to_s =~ pattern }

      files = rank(entries, query, pattern).first(LIMIT).map do |e|
        { path: e.path.to_s, blob_id: e.id, type: e.type.to_s }
      end

      success(payload: { files: })
    end

    private

    def rank(entries, query, pattern)
      entries.sort_by do |e|
        name = File.basename(e.path.to_s)
        if name.downcase == query.downcase then 0
        elsif name =~ pattern             then 1
        else                                   2
        end
      end
    end
  end
end
