# frozen_string_literal: true

module Repos
  module Files
    # Commits one or more file actions (add / update / remove / rename) via the
    # web editor. Creates a new branch if the target branch doesn't exist yet.
    #
    # Returns a legacy hash payload for controller compatibility:
    #   { status: :success, data: { commit:, new_branch: } }
    #   { status: :error,   http_status:, message: }
    #
    # Usage:
    #   result = Repos::Files::CommitService.new(current_user, repo, files, options).call
    class CommitService < Service::RepoBase
      # Raised when a file has been concurrently modified.
      ConflictError = Class.new(Service::ConflictError)

      VALID_ACTIONS = %w[add update remove rename].freeze

      def initialize(current_user, repo, files, options = {})
        super(repo, current_user, options)
        @files = files.select { |f| VALID_ACTIONS.include?(f[:method].to_s) }
      end

      def call
        validate!
        normalise_actions!

        branch = repository.find_branch(options[:branch])
        if branch.nil?
          branch    = create_new_branch!
          new_branch = branch&.name
        end

        newrev = repository.multi_action(
          current_user,
          ref_name:             branch.canonical_name,
          message:              options[:message],
          actions:              @actions,
          author_name:          options[:committer_name].presence,
          author_email:         options[:committer_email].presence,
          remote_ip:            options[:ip],
          validate_push_config: options[:validate_push_config],
          is_webide:            !!options[:is_webide]
        )

        commit = repository.commit(newrev)
        return error_response(400, I18n.t('repos.files.errors.commit_failed')) unless commit

        repository.expire_cache(branch.name)
        { status: :success, data: { commit: ::Commit.new(commit), new_branch: } }
      rescue ConflictError => ex
        error_response(409, ex.message)
      rescue Service::ValidationError, Gitskiff::Git::Index::IndexError => ex
        error_response(403, ex.message)
      rescue Repos::PushConfigs::Errors::BaseError => ex
        error_response(400, ex.message)
      rescue => ex
        if ex.is_a?(NoMethodError) && repository.tag_names.include?(options[:branch])
          return error_response(400, I18n.t('repos.files.errors.branch_name_conflicts_with_tag', branch: options[:branch]))
        end
        Gitskiff::AppLogger.info(service: self.class.name, repo_id: repo.id,
                                  error: ex.class.name, message: ex.message)
        error_response(400, I18n.t('repos.files.errors.update_failed'))
      end

      protected

      def validate!
        super
        validate_member_limit!
        validate_online_edit_enabled!
        validate_push_permission!
        validate_branch_context!
        validate_file_list!
        validate_commit_message!
        validate_no_readonly_edits!
      end

      private

      def create_new_branch!
        result = Repos::Branches::CreateService.new(
          repo, current_user,
          branch_name: options[:branch],
          ref:         options[:start_branch]
        ).call
        raise Service::ValidationError, result.message unless result.success?
        result.payload[:branch]
      end

      def normalise_actions!
        @actions = @files.map do |file|
          case file[:method].to_s.to_sym
          when :add    then { action: :create, file_path: file[:path], content: file[:content] }
          when :update then { action: :update, file_path: file[:path], content: file[:content] }
          when :remove then { action: :delete, file_path: file[:path] }
          when :rename then { action: :move, file_path: file[:new_path], previous_path: file[:path], content: file[:content] }
          else raise Service::ValidationError, I18n.t('repos.files.errors.invalid_action', action: file[:method])
          end
        end
      end

      def validate_member_limit!
        raise Service::BusinessError, I18n.t('repos.files.errors.member_limit') if repo.overflow_message.present?
      end

      def validate_online_edit_enabled!
        raise Service::ForbiddenStateError, I18n.t('repos.files.errors.online_edit_disabled') unless repo.online_edit_enabled
      end

      def validate_push_permission!
        raise Service::AuthorizationError, I18n.t('repos.files.errors.no_push_permission')           unless repo.allow_push?(current_user, options[:branch])
      end

      def validate_branch_context!
        if options[:branch] == options[:start_branch]
          raise Service::ValidationError, I18n.t('repos.files.errors.same_branch')
        end
        unless repository.branch_exists?(options[:branch]) || repository.branch_exists?(options[:start_branch])
          raise Service::NotFoundError, I18n.t('repos.files.errors.branch_not_found')
        end
      end

      def validate_file_list!
        raise Service::ValidationError, I18n.t('repos.files.errors.empty_file_list') if @files.empty?

        @files.each do |file|
          next if file[:last_commit_id].blank?
          last = repository.last_commit_for_path(options[:branch], file[:path])
          if last && last.id != file[:last_commit_id]
            raise ConflictError, I18n.t('repos.files.errors.file_modified', path: file[:path])
          end
        end
      end

      def validate_commit_message!
        raise Service::ValidationError, I18n.t('repos.files.errors.empty_commit_message') if options[:message].blank?
      end

      def validate_no_readonly_edits!
        return unless repo.paid_team_and_can_readonly?

        branch = repository.find_branch(options[:branch])
        return if branch.nil?

        readonly_items = repo.readonly_items_under_branch(branch.name)
        return if readonly_items.blank?

        @files.each do |file|
          paths_to_check = [ file[:path], file[:new_path] ].compact.uniq.reject { |p| p == file[:path] && file[:new_path].nil? }
          paths_to_check = [ file[:path] ] if paths_to_check.empty?
          if paths_to_check.any? { |p| ReadonlyItem.path_readonly?(readonly_items, p) }
            raise Service::ForbiddenStateError, I18n.t('repos.files.errors.readonly_path', path: file[:path])
          end
        end
      end

      def error_response(http_status, message)
        { status: :error, http_status:, message: }
      end
    end
  end
end
