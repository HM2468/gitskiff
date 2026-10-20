# frozen_string_literal: true

module Repos
  module Wikis
    ValidationError  = Class.new(StandardError)
    ConflictError    = Class.new(StandardError)
    RepoActionError  = Class.new(StandardError)

    class BaseService < Teams::BaseService
      include ApplicationHelper
      include Gitskiff::EncodingHelper

      attr_accessor :team, :current_user, :repo, :params, :wiki_space

      CREATE_TOKEN    = '.keep'
      FILE_EMPTY_NAME = 'Unnamed page'
      MAX_FILE_SIZE   = 200 * 1024**2
      MAX_FILES       = 1000

      def initialize(team, current_user, wiki_space, params = {})
        @wiki_space   = wiki_space
        @team         = team
        @current_user = current_user
        @params       = params.dup
      end

      def gollum_wiki
        return @gollum_wiki if @gollum_wiki.present?
        @repo        ||= @wiki_space.repo
        @gollum_wiki   = @wiki_space.wiki
        return nil if @gollum_wiki.blank?
        @gollum_wiki
      rescue => ex
        Gitskiff::AppLogger.info "#{self.class.name}#gollum_wiki: #{ex}"
        nil
      end

      def find_page(title, parent, version_id = nil, is_file = 1)
        return nil if gollum_wiki.blank? || title.blank? || !gollum_wiki.exists?
        path = parent.present? ? File.join(parent, title) : title
        find_page_by_path(path, version_id, is_file)
      end

      def find_page_by_path(path, version_id = nil, is_file = 1)
        if is_file.to_i == 1
          type = :blob
          ext  = params[:extname].presence || '.md'
          gollum_wiki.get_wiki_page("#{path}#{ext}", sha: version_id.presence || Gitskiff::Wiki::BRANCH, type:) ||
            gollum_wiki.get_wiki_page("#{path}.markdown", sha: version_id.presence || Gitskiff::Wiki::BRANCH, type:)
        else
          gollum_wiki.get_wiki_page(path, sha: version_id.presence || Gitskiff::Wiki::BRANCH, type: :tree)
        end
      end

      def get_node_by_id(id)
        return nil if @wiki_space.blank?
        @wiki_space.wiki_nodes.find_by(id:)
      end

      def repository
        @repository ||= gollum_wiki.repository
      end

      def invalidate_wiki_list_cache
        return if wiki_space.blank?

        [ false, true ].each do |with_content|
          Rails.cache.delete([ 'list_server_', wiki_space.id, with_content, wiki_space.last_updated_at.to_f ].join('@'))
        end
      end

      def error(message)
        { code: 400, msg: message }
      end

      private

      def zip_to_actions(zip_path)
        actions       = []
        num_files     = 0
        free_file_size = MAX_FILE_SIZE

        Zip::File.open(zip_path) do |zip_file|
          zip_file.each do |entry|
            next unless entry.ftype == :file
            next unless entry.name_safe?
            next unless (free_file_size - entry.size) > 0
            next unless num_files < MAX_FILES

            file_content = entry.get_input_stream.read
            next if detect_binary?(file_content)

            file_content = zip_encode_utf8(file_content)
            file_content = '.keep' if file_content.empty?
            file_path    = action_file_path(zip_encode_utf8(entry.name))

            num_files      += 1
            free_file_size -= entry.size
            actions << { action: :create, file_path:, content: file_content }
          end
        end
        actions
      end

      def action_file_path(file_path)
        if file_path.downcase.end_with?(*%w[.mdown .md .mkdn .mdwn .markdown])
          file_path
        else
          "#{file_path}.md"
        end
      end
    end

    class Validator
      class << self
        def check!(action, payload)
          case action
          when :update then validate_update(payload)
          when :create then validate_create(payload)
          end
        end

        def validate_update(payload)
          title = payload[:title]
          if title.blank? || title.include?('/') || title.length > 255
            raise ValidationError, 'The title cannot be empty or contain /, and must be within 255 characters'
          end
        end

        def validate_create(payload)
          title     = payload[:title]
          parent_id = payload[:parent_id].to_i

          unless %w[file folder].include?(payload[:type].to_s)
            raise ValidationError, 'Invalid type parameter'
          end

          if title.present? && (title.include?('/') || title.length > 255)
            raise ValidationError, 'Title is empty or contains /, please enter again'
          end

          if parent_id > 0 && WikiNode.find_by(id: parent_id).blank?
            raise ValidationError, 'Parent node does not exist, please get the directory list again'
          end
        end
      end
    end
  end
end
