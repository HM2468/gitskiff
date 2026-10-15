# frozen_string_literal: true

module Markdown
  # Relative links in a repository file point into the repository: resolved
  # against the file's directory (or the repo root for "/x"), then linked to the
  # blob page, the raw file (img / video / audio) or the tree page (directories,
  # paths not found). Blob ids come from one batched Gitaly call per render.
  #
  # Needs context repo and ref; path is the file (blob: true) or directory shown.
  class RepoLinks
    LINK_ATTRS = { 'a' => 'href', 'img' => 'src', 'video' => 'src', 'audio' => 'src' }.freeze
    BLOB_MODES = %w[100644 100755 120000].freeze

    def self.call(doc, context)
      return if context[:repo].blank? || context[:ref].blank?

      new(doc, context).call
    end

    def initialize(doc, context)
      @doc = doc
      @repo = context[:repo]
      @ref = context[:ref]
      path = context[:path].to_s
      @base = context[:blob] ? File.dirname(path) : path
    end

    def call
      targets = @doc.css(LINK_ATTRS.keys.join(', ')).filter_map do |node|
        attr = LINK_ATTRS[node.name]
        uri = relative_uri(node[attr])
        [ node, attr, uri, resolve(uri.path) ] if uri
      end
      return if targets.empty?

      blobs = blob_ids(targets.map(&:last).uniq)
      targets.each do |node, attr, uri, path|
        url = url_for(path, blobs[path], raw: attr == 'src', anchor: uri.fragment)
        node[attr] = url if url
      end
    end

    private

    # Only paths inside the repo: no scheme, host, bare #anchor or ?query
    def relative_uri(value)
      return if value.blank?

      uri = URI.parse(value)
      uri if uri.scheme.nil? && uri.host.nil? && uri.path.present?
    rescue URI::Error
      nil
    end

    # Repo-relative path without leading "/"; ".." never climbs above the root
    def resolve(link_path)
      link_path = URI::DEFAULT_PARSER.unescape(link_path)
      base = link_path.start_with?('/') ? '/' : "/#{@base}"
      Pathname(base).join(link_path.delete_prefix('/')).cleanpath.to_s.delete_prefix('/')
    end

    def blob_ids(paths)
      paths = paths.compact_blank
      return {} if paths.empty?

      @repo.repository.blobs_at(paths.map { |path| [ @ref, path ] }, blob_size_limit: 0)
           .select { |blob| BLOB_MODES.include?(blob.mode) }
           .to_h { |blob| [ blob.path, blob.id ] }
    rescue StandardError => e
      Rails.logger.warn("[markdown] repo link lookup failed for #{@repo.id}: #{e.class}: #{e.message}")
      {}
    end

    def url_for(path, blob_id, raw:, anchor:)
      repo = [ @repo.namespace.path, @repo.path ]
      if blob_id
        helper = raw ? :repo_raw_path : :repo_blob_path
        routes.public_send(helper, *repo, blob_id, ref: @ref, path:, anchor:)
      elsif !raw
        routes.repo_tree_path(*repo, [ @ref, path ].compact_blank.join('/'), anchor:)
      end
    end

    def routes
      Gitskiff::Routes.url_helpers
    end
  end
end
