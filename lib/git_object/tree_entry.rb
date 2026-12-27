# frozen_string_literal: true

module GitObject
  class TreeEntry
    include Gitskiff::EncodingHelper
    extend GitObject::WrapsGitalyErrors

    attr_accessor :id, :root_id, :tree_id, :name, :path, :flat_path, :type,
      :mode, :commit_id, :submodule_url, :size

    class << self
      # Get list of tree objects
      # for repository based on commit sha and path
      def where(repository, sha, path = nil, recursive = false, pagination_params = nil)
        path = nil if path == '' || path == '/'

        tree_entries(repository, sha, path, recursive, pagination_params)
      end

      def tree_entries(repository, sha, path, recursive, pagination_params = nil)
        wrapped_gitaly_errors do
          repository.gitaly_commit_client.tree_entries(repository, sha, path, recursive, pagination_params)
        end
      end
    end

    def initialize(options)
      %w[id root_id tree_id name path flat_path type mode commit_id size].each do |key|
        self.send("#{key}=", options[key.to_sym]) # rubocop:disable GitskiffSecurity/PublicSend
      end
    end

    def name
      encode! @name
    end

    def path
      encode! @path
    end

    def flat_path
      encode! @flat_path
    end

    def dir?
      type == :tree
    end

    def file?
      type == :blob
    end

    def submodule?
      type == :commit
    end

    alias_method :blob?, :file?
    alias_method :tree?, :dir?
  end
end
