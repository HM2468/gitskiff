# frozen_string_literal: true

module Repos
  # Serves the repo settings "LFS files" page: object list from the lfsd
  # admin API merged with file paths resolved from the git pointer blobs on
  # the default branch.
  class LfsObjectsService
    POINTER_BATCH = 100

    LfsServerUnavailable = Class.new(StandardError)

    def initialize(repo)
      @repo = repo
    end

    # One page of LFS objects stored for the repo.
    # Returns { 'total' =>, 'total_size' =>, 'objects' => [{oid, size, created_at}] }.
    def list(page: 1, per_page: 25)
      query = { limit: per_page, offset: [(page.to_i - 1) * per_page, 0].max }
      response = RestClient::Request.execute(
        method: :get,
        url: "#{admin_url}/admin/repos/#{@repo.path_with_namespace.downcase}/objects?#{query.to_query}",
        headers: { 'X-Internal-Token' => internal_token },
        timeout: 5
      )
      JSON.parse(response.body)
    rescue StandardError => e
      raise LfsServerUnavailable, e.message
    end

    # LFS oid -> [file paths] for every pointer blob on the default branch.
    # Cached for a day; the cost is one recursive ls-tree plus pointer
    # batches over every blob.
    def paths_by_oid
      return {} if @repo.repository.empty?

      Rails.cache.fetch(['repos', @repo.id, 'lfs_paths', head_sha], expires_in: 1.day) do
        build_paths_by_oid
      end
    end

    private

    def build_paths_by_oid
      blobs = raw_repository.ls_tree(@repo.default_branch, trees: false)
      return {} if blobs.empty?

      pointers = blobs.each_slice(POINTER_BATCH).flat_map do |chunk|
        GitObject::Blob.batch_lfs_pointers(raw_repository, chunk.map(&:id)).select(&:lfs_pointer?)
      end

      blob_id_to_path = blobs.each_with_object({}) { |b, h| h[b.id] = b.path }
      pointers.each_with_object({}) do |pointer, result|
        (result[pointer.lfs_oid] ||= []) << blob_id_to_path[pointer.id]
      end
    end

    def raw_repository
      @raw_repository ||= @repo.repository.raw_repository
    end

    def head_sha
      @head_sha ||= raw_repository.commit(@repo.default_branch)&.id || @repo.default_branch
    end

    def admin_url
      # Qualify with :: — inside the Repos namespace a bare `Settings`
      # resolves to Repos::Settings (the settings service namespace).
      ::Settings.lfs.admin_url.to_s.sub(%r{/\z}, '')
    end

    def internal_token
      ::Settings.gitskiff.internal_token
    end
  end
end
