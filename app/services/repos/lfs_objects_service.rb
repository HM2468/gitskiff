# frozen_string_literal: true

module Repos
  # Serves the repository's "LFS files" page (LfsFilesController, a code
  # page): object list from the lfsd admin API merged with file paths
  # resolved from the git pointer blobs on each local branch.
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
      query = { limit: per_page, offset: [ (page.to_i - 1) * per_page, 0 ].max }
      path = "/admin/repos/#{@repo.path_with_namespace.downcase}/objects?#{query.to_query}"
      response = Gitskiff::HttpRequest.request(
        :get, "#{admin_url}#{path}", headers: signed_headers(method: :get, path:), timeout: 5
      )
      raise LfsServerUnavailable, "HTTP #{response.code}" unless response.success?

      JSON.parse(response.body)
    rescue StandardError => e
      raise LfsServerUnavailable, e.message
    end

    # Fetches an object through lfsd's internal endpoint. For object stores the
    # response is a redirect to a short-lived signed URL; local storage returns
    # the object body directly. filename names the download: lfsd makes either
    # answer an attachment saved under that name (on the object store the
    # disposition is signed into the URL, since a redirect's own headers never
    # reach the browser), so the file keeps its name instead of the oid.
    def download(oid, filename: nil)
      query = { filename: filename }.compact.to_query
      path = "/admin/repos/#{@repo.path_with_namespace.downcase}/objects/#{oid}"
      path = "#{path}?#{query}" if query.present?
      Gitskiff::HttpRequest.request(:get, "#{admin_url}#{path}", headers: signed_headers(method: :get, path:), timeout: 30)
    end

    # LFS oid -> { file path -> [branch names] } covering every scanned
    # branch. Branch names are ordered most-recently-updated first, with the
    # default branch first among its own list. Trees are listed per branch
    # (attribution lives in each branch's tree), but pointer identification
    # is deduplicated at repository granularity — branches share most blobs,
    # so each unique blob id is checked exactly once per scan.
    def paths_by_oid
      return {} if @repo.repository.empty?

      # One ls-tree per branch plus chunked pointer batches on the deduped
      # blob union — deliberately outside the per-request invocation
      # guard's budget.
      GitalyClient.allow_n_plus_1_calls do
        branch_blobs = scanned_branches.to_h { |b| [ b, branch_blobs(b) ] }
        pointer_by_blob_id = lfs_pointers_by_blob_id(branch_blobs.values.flatten.map(&:id).uniq)

        result = Hash.new { |h, oid| h[oid] = {} }
        branch_blobs.each do |branch, blobs|
          blobs.each do |blob|
            pointer = pointer_by_blob_id[blob.id]
            next unless pointer

            (result[pointer.lfs_oid][blob.path] ||= []) << branch.name
          end
        end
        result
      end
    end

    # Number of LFS pointer files on the ref's tree — the count beside the
    # ref bar's LFS files entry, so it follows the branch switch. It comes
    # from the git tree, not from lfsd: lfsd knows what the repository
    # stores, not which branch a file is on. Only blobs of pointer size go
    # through the pointer check, and the result is keyed by the commit id (a
    # commit's tree never changes), expiring only to bound memory.
    def pointer_count(ref)
      return 0 if @repo.repository.empty?

      commit_id = raw_repository.commit(ref)&.id
      return 0 unless commit_id

      Rails.cache.fetch([ 'repos', @repo.id, 'lfs_pointer_count', commit_id ], expires_in: 1.day) do
        GitalyClient.allow_n_plus_1_calls do
          candidates = raw_repository.ls_tree(ref, trees: false).select do |entry|
            entry.type == :blob && GitObject::Blob.size_could_be_lfs?(entry.size.to_i)
          end
          pointer_by_blob_id = lfs_pointers_by_blob_id(candidates.map(&:id).uniq)
          candidates.count { |entry| pointer_by_blob_id.key?(entry.id) }
        end
      end
    end

    # Branch names in display order: default branch first, then the most
    # recently updated branches (excluding the default).
    def branch_order
      @branch_order ||= begin
        recent = recent_branch_names - [ @repo.default_branch ]
        [ @repo.default_branch, *recent ]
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
        scanned = [ default, *scanned.reject { |b| b.name == @repo.default_branch } ] if default && !scanned.include?(default)
        scanned
      end
    end

    private

    def signed_headers(method:, path:)
      Gitskiff::Auth::InternalSigner.sign_headers(internal_token, method:, path:)
    end

    def internal_token
      ::Settings.gitskiff.internal_token
    end

    # All blobs on the branch's tree, cached per branch tip so pushes only
    # invalidate the touched branch.
    def branch_blobs(branch)
      Rails.cache.fetch([ 'repos', @repo.id, 'lfs_blobs', branch.name, branch.target ], expires_in: 1.day) do
        raw_repository.ls_tree(branch.name, trees: false)
      end
    end

    # blob id -> pointer, for the given ids. Identification itself cannot be
    # cached long-term (blob ids alone don't key a stable entry without the
    # repo), so it re-runs per scan over the deduplicated union.
    def lfs_pointers_by_blob_id(blob_ids)
      blob_ids.each_slice(POINTER_BATCH).each_with_object({}) do |chunk, result|
        GitObject::Blob.batch_lfs_pointers(raw_repository, chunk).select(&:lfs_pointer?).each do |pointer|
          result[pointer.id] = pointer
        end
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
      ::Settings.gitskiff.lfs_url.to_s.sub(%r{/\z}, '')
    end
  end
end
