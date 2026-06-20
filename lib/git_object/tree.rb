# frozen_string_literal: true

module GitObject
  class Tree
    include Gitskiff::EncodingHelper

    attr_accessor :repository, :sha, :name, :path, :entries, :id

    class << self
      # tree or blob
      #
      # @param repository [GitObject::Repository, Repository]
      # @param sha [String]
      # @param path [String, nil]
      # @param recursive [Boolean]
      # @return [GitObject::Tree, nil]
      def where(repository, sha, path = nil, recursive = false, pagination_params = nil)
        path = nil if path == '' || path == '/'
        name = path ? File.basename(path) : ''
        entries, _ = get_entries(repository, sha, path, recursive, pagination_params)

        new(
          repository:,
          sha:,
          name:,
          path:,
          entries:,
          id: entries[0]&.tree_id
        )
      rescue GitObject::CommandError => e
        Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{repository} #{e}"
        nil
      end

      # @param ref [String] tag name, branch name, commit sha, tree sha
      #
      # @exception GitObject::Repository::GitError
      def ls_tree(repository, ref, recursive = false, max_count = 0)
        entries = repository.ls_tree(ref, recursive:, max_count:)

        new(
          repository:,
          sha: ref,
          name: '',
          path: '',
          entries:
        )
      end

      def get_entries(repository, sha, path, recursive = false, pagination_params = nil)
        GitObject::TreeEntry.where(repository, sha, path, recursive, pagination_params)
      end
    end

    def initialize(options)
      %w[repository sha name path entries id].each do |key|
        self.send("#{key}=", options[key.to_sym])
      end
    end

    def name
      encode! @name
    end

    def path
      encode! @path
    end

    def empty?
      entries.empty?
    end

    def up_dir?
      path && path != ''
    end

    def tree?
      path.blank? || !entries.empty?
    end

    def blob?
      path.present? && entries.empty?
    end

    def blobs
      entries.select(&:blob?)
    end

    def trees
      entries.select(&:tree?)
    end

    def submodules
      entries.select(&:submodule?)
    end

    def sorted_entries
      trees + blobs + submodules
    end

    # only blob entry
    def get_entry(reg)
      bs = blobs
      reg.each do |r|
        file = bs.find { |e| e.name =~ /#{r}/i }
        return file if file
      end
      nil
    end

    def get_blob(reg)
      bs = blobs
      reg.each do |r|
        file = bs.find { |e| e.name =~ /#{r}/i }
        if file
          b = GitObject::Blob.raw(repository, file.id)
          b.name = file.name
          b.path = file.path
          b.mode = file.mode
          b.commit_id = file.commit_id
          return b
        end
      end
      nil
    end

    def get_blobs_with_suffix(suffix)
      items = []
      blobs.each do |entry, results|
        next unless entry.name.end_with?(suffix)
        items << [ sha, entry.path ]
      end

      return unless items.present?

      repository.batch_blobs(items)
    end
  end
end
