# frozen_string_literal: true

module Lfsd
  # The lfsd admin API (golang/git-lfs, cmd/lfsd/admin.go). Every call is
  # signed with the internal token, and a repository is named by its id —
  # lfsd keys its object links by repos.id, which neither a team or
  # repository rename nor a transfer changes. Used by the LFS files page
  # (Repos::LfsObjectsService), repository deletion (Lfsd::UnlinkRepoJob)
  # and the backfill of links from before repositories were keyed by id
  # (Lfsd::BackfillService). A failed call raises Lfsd::LfsServerUnavailable;
  # #finalize raises Lfsd::LegacyLinksRemain while links without a
  # repository id remain.
  class Client
    TIMEOUT = 10
    # An object download may wait for the object store.
    DOWNLOAD_TIMEOUT = 30

    def initialize(url: ::Settings.gitskiff.lfs_url, token: ::Settings.gitskiff.internal_token)
      @base_url = url.to_s.sub(%r{/\z}, '')
      @token = token
    end

    # One page of the repository's verified objects, largest first:
    # { 'total' =>, 'total_size' =>, 'objects' => [{ 'oid', 'size', 'created_at' }] }.
    def repo_objects(repo_id, limit:, offset:)
      get_json("/admin/repos/#{repo_id}/objects?#{ { limit:, offset: }.to_query }")
    end

    # The object itself. Local storage answers with the body, an object
    # store with a redirect to a short-lived signed URL; the response is
    # returned as it is and the caller decides what a 3xx means. filename
    # names the download: lfsd makes either answer an attachment saved
    # under that name.
    def object(repo_id, oid, filename: nil)
      query = { filename: }.compact.to_query
      path = "/admin/repos/#{repo_id}/objects/#{oid}"
      path = "#{path}?#{query}" if query.present?
      request(:get, path, timeout: DOWNLOAD_TIMEOUT)
    end

    # The oids, at most 1000, without a verified object linked to the
    # repository.
    def missing_objects(repo_id, oids, timeout: TIMEOUT)
      post_json("/admin/repos/#{repo_id}/objects/missing", { oids: }, timeout:).fetch('missing')
    end

    # Removes every link of the repository — it is being deleted; lfsd's
    # janitor then deletes the objects no other repository has. Returns the
    # number of links removed.
    def unlink_repo(repo_id)
      parse(request(:delete, "/admin/repos/#{repo_id}/links")).fetch('unlinked')
    end

    # State of the legacy-link backfill: { 'legacy_column' =>,
    # 'legacy_links' =>, 'unresolved' => [{ 'repo_name', 'links' }],
    # 'repos' => [{ 'repo_id', 'links' }] }.
    def repo_links
      get_json('/admin/repo-links')
    end

    # Moves the legacy links of each owner/repo name onto its repository
    # id, in place and in one transaction. Returns { 'moved' =>,
    # 'duplicates' =>, 'recounted' =>, 'unresolved' => [...] }, or
    # { 'skipped' => true, 'reason' => } once there is no legacy column.
    # map: { 'owner/repo' => repo id }.
    def backfill(map)
      post_json('/admin/repo-links/backfill', { map: })
    end

    # Makes repo_id NOT NULL and drops the legacy owner/repo column, once
    # no link lacks an id; raises LegacyLinksRemain while some do.
    def finalize
      response = request(:post, '/admin/repo-links/finalize')
      # 409 is the refusal, with the number of links still without an id
      raise LegacyLinksRemain.new(JSON.parse(response.body).fetch('remaining', 0)) if response.code == 409

      parse(response)
    rescue JSON::ParserError => e
      raise LfsServerUnavailable, "invalid JSON: #{e.message}"
    end

    private

    def get_json(path)
      parse(request(:get, path))
    end

    def post_json(path, body, timeout: TIMEOUT)
      parse(request(:post, path, body: body.to_json, headers: { 'Content-Type' => 'application/json' }, timeout:))
    end

    def parse(response)
      raise LfsServerUnavailable, "HTTP #{response.code}" unless response.success?

      JSON.parse(response.body)
    rescue JSON::ParserError => e
      raise LfsServerUnavailable, "invalid JSON: #{e.message}"
    end

    # The signature covers the method, the path with its query and the exact
    # body sent — an empty one for GET and DELETE.
    def request(method, path, body: nil, headers: {}, timeout: TIMEOUT)
      signed = Gitskiff::Auth::InternalSigner.sign_headers(@token, method:, path:, body: body.to_s)
      Gitskiff::HttpRequest.request(method, "#{@base_url}#{path}", body:, headers: headers.merge(signed), timeout:)
    rescue StandardError => e
      raise LfsServerUnavailable, e.message
    end
  end
end
