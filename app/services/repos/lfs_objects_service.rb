# frozen_string_literal: true

module Repos
  # Serves the repo settings "LFS files" page: object list from the lfsd
  # admin API merged with file paths resolved from the git pointer blobs on
  # each local branch.
  class LfsObjectsService
    POINTER_BATCH = 100
    # Only the most recently updated branches are scanned — full-tree pointer
    # resolution is O(branches × tree size), so stale branches are skipped.
    MAX_SCANNED_BRANCHES = 50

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

    # Fetches an object through lfsd's internal endpoint. For object stores the
    # response is a redirect to a short-lived signed URL; local storage returns
    # the object body directly.
    def download(oid)
      RestClient::Request.execute(
        method: :get,
        url: "#{admin_url}/admin/repos/#{@repo.path_with_namespace.downcase}/objects/#{oid}",
        headers: { 'X-Internal-Token' => internal_token },
        max_redirects: 0,
        timeout: 30
      ) { |response, _request, _result| response }
    end

    # LFS oid -> { file path -> [branch names] } covering every scanned
    # branch. Branch names are ordered most-recently-updated first, with the
    # default branch first among its own list. Each branch is cached for a
    # day keyed by its tip commit, so pushes only invalidate the touched
    # branch.
    def paths_by_oid
      return {} if @repo.repository.empty?

      result = Hash.new { |h, oid| h[oid] = {} }
      scanned_branches.each do |branch|
        branch_pointers(branch).each do |oid, path|
          (result[oid][path] ||= []) << branch.name
        end
      end
      result
    end

    # Branch names in display order: default branch first, then the most
    # recently updated branches (excluding the default).
    def branch_order
      @branch_order ||= begin
        recent = recent_branch_names - [@repo.default_branch]
        [@repo.default_branch, *recent]
      end
    end

    # Total number of local branches, regardless of the scan cap.
    def branch_count
      @branch_count ||= @repo.repository.branch_count
    end

    # Branches whose pointer files are resolved, most recent first. The
    # default branch is always scanned even when it falls outside the
    # recency cap.
    def scanned_branches
      @scanned_branches ||= begin
        branches = local_branches
        scanned = branches.first(MAX_SCANNED_BRANCHES)
        default = branches.find { |b| b.name == @repo.default_branch }
        scanned = [default, *scanned.reject { |b| b.name == @repo.default_branch }] if default && !scanned.include?(default)
        scanned
      end
    end

    private

    # [oid, path] pairs for every LFS pointer blob on the branch, cached
    # per branch tip.
    def branch_pointers(branch)
      Rails.cache.fetch(['repos', @repo.id, 'lfs_paths', branch.name, branch.target], expires_in: 1.day) do
        blobs = raw_repository.ls_tree(branch.name, trees: false)
        next [] if blobs.empty?

        pointers = blobs.each_slice(POINTER_BATCH).flat_map do |chunk|
          GitObject::Blob.batch_lfs_pointers(raw_repository, chunk.map(&:id)).select(&:lfs_pointer?)
        end

        blob_id_to_path = blobs.each_with_object({}) { |b, h| h[b.id] = b.path }
        pointers.filter_map { |p| [p.lfs_oid, blob_id_to_path[p.id]] }
      end
    end

    def recent_branch_names
      @recent_branch_names ||= local_branches.map(&:name)
    end

    # Local branches ordered most-recently-updated first.
    def local_branches
      @local_branches ||= raw_repository.local_branches(sort_by: 'updated_desc')
    end

    def raw_repository
      @raw_repository ||= @repo.repository.raw_repository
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
