# frozen_string_literal: true

module Repos
  module Files
    # Builds a nested file tree for a given branch ref.
    #
    # Optionally marks image files and read-only paths so the UI can
    # display inline previews and lock indicators without extra requests.
    #
    # Usage:
    #   result = Repos::Files::TreeService.new(repo, current_user, ref).call
    #   result[:status] == :success
    #   result[:data]   # => nested tree array
    class TreeService < Service::RepoBase
      def initialize(repo, current_user, ref, options = {})
        super(repo, current_user, options)
        @ref = ref
      end

      def call
        validate!

        tree = build_tree
        annotate_tree!(tree)
        { status: :success, data: tree }
      rescue Service::Error => ex
        { status: :error, http_status: ex.http_status, message: ex.message }
      rescue => ex
        { status: :error, http_status: 400, message: ex.message }
      end

      protected

      def validate!
        super
        raise Service::NotFoundError, I18n.t('repos.files.errors.branch_not_found')           unless repository.branch_exists?(@ref)
      end

      private

      def annotate_tree!(tree)
        mark_images!(tree) if options[:mark_image].present?
        return unless repo.paid_team_and_readonly_enabled?

        readonly_items = repo.readonly_items_under_branch(@ref)
        mark_readonly!(tree, readonly_items) if readonly_items.exists?
      end

      def mark_images!(tree)
        tree.each do |item|
          is_dir = item[:type] == :tree
          item[:is_image] = is_dir ? false : image_path?(item[:path])
          item[:raw_url]  = item[:is_image] ? raw_url_for(item[:path]) : nil
          mark_images!(item[:children]) if is_dir
        end
      end

      def mark_readonly!(tree, readonly_items)
        tree.each do |item|
          is_dir = item[:type] == :tree
          check_path = is_dir ? "#{item[:path]}/" : item[:path]
          item[:readonly] = ReadonlyItem.path_readonly?(readonly_items, check_path)
          mark_readonly!(item[:children], readonly_items) if is_dir
        end
      end

      def image_path?(path)
        %w[.jpg .jpeg .png .gif .webp].include?(File.extname(path).downcase)
      end

      def raw_url_for(path)
        Gitskiff::Routes.url_helpers.repo_raw_path(repo, File.join(@ref, path))
      end

      def build_tree
        root = TreeEntry.new('', :tree)

        repository.ls_files(@ref).each do |blob_path|
          parts   = blob_path.split('/')
          current = root
          parts.each_with_index do |part, i|
            if i == parts.length - 1
              current.children[part] = TreeEntry.new(blob_path, :blob)
            else
              current.children[part] ||= TreeEntry.new(parts[0..i].join('/'), :tree)
              current = current.children[part]
            end
          end
        end

        root.to_h[:children]
      end

      # Value object representing a file tree node.
      class TreeEntry
        attr_reader :path, :type

        def initialize(path, type)
          @path     = path
          @type     = type
          @children = {}
        end

        def name = File.basename(path)
        def children = @children

        def to_h
          h = { path:, type:, name: }
          h[:children] = @children.values.map(&:to_h) unless @children.empty?
          h
        end
      end
    end
  end
end
