# frozen_string_literal: true

module Gitskiff
  class WikiPage
    attr_reader :wiki, :sha, :path, :type

    EXTNAME = '.md'.freeze

    # @param wiki [Gitskiff::Wiki]
    # @param sha  [String]
    # @param path [String]
    # @param type [Symbol] :blob or :tree
    def initialize(wiki, sha, path, type: :blob)
      @wiki = wiki
      @sha  = sha
      @path = path
      @type = type
    end

    def page
      @page ||= case type
                when :blob then wiki.blob_at(sha, path)
                when :tree then wiki.tree(sha, path)
                else raise "unknown WikiPage type: #{type}"
                end
    end

    def exists?  = !page.nil?
    def binary?  = page.binary?
    def blob?    = type == :blob

    def oid      = page.id
    def name     = @name     ||= File.basename(path)
    def extname  = @extname  ||= File.extname(path)
    def filename = name
    def format   = :md

    def parent
      @parent ||= path.split('/')[0..-2].join('/').presence
    end

    def title
      @title ||= Wiki.strip_filename(name, type)
    end

    def content
      page.data
    end

    def message
      version&.message
    end

    def version
      @version ||= versions(limit: 1).first
    end

    def versions(options = {})
      options = options.reverse_merge(path:, limit: 20, offset: 0, follow: false, ref: Gitskiff::Wiki::BRANCH)
      wiki.versions(options).map { |v| Commit.new(v) }
    end

    def commit_total(options)
      options = options.reverse_merge(path:, ref: Gitskiff::Wiki::BRANCH)
      wiki.repository.commit_count(Gitskiff::Wiki::BRANCH, options)
    end

    def commit    = version
    def version_id = commit&.id

    def created_at
      version&.date
    end
  end
end
