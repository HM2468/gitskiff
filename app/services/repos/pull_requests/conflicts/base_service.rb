# frozen_string_literal: true

module PullRequests
  module Conflicts
    class BaseService
      ValidationError = Class.new(StandardError)

      include Gitskiff::Routes.url_helpers, PunditCan, ::MarkupHelper

      attr_reader :current_user, :pull_request, :options

      delegate :t, to: :I18n
      delegate :encode!, to: 'Gitskiff::EncodingHelper'
      delegate :encode_binary, to: 'Gitskiff::EncodingHelper'
      delegate :target_repo, :target_branch,
               :source_repo, :source_branch,
               :pull_head, :diff_refs, to: :pull_request

      def initialize(current_user, pull_request, **options)
        @current_user = current_user
        @pull_request = pull_request
        @options      = options
      end

      def call
        validate!
      end

      protected

      def raise_error(message)
        raise ValidationError, message
      end

      def validate!
        pull_request_validate!
        repo_validate!
        authorize_validate!
        readonly_validate!
        branches_validate!
        conflicts_validate!
      end

      def pull_request_validate!
        raise_error t('pull_request.conflict.non_opened') unless pull_request.opened?
      end

      def repo_validate!
        raise_error t('pull_request.conflict.non_reslove') if target_repo.nil? || source_repo.nil?
      end

      # Note:
      def authorize_validate!
        allow = can?(current_user, :push_code, source_repo)
        if allow && protected_branch = source_repo.fetch_protected_branch_by_name(source_branch)
          if protected_branch.is_readonly?
            allow = false
          elsif protected_branch.protected?
            allow = protected_branch.really_protected_allow_push?(current_user)
            raise_error t('repo.repository.branch_not_push') unless allow
          end
        end

        allow = allow && source_repo.match_branch_rule?(current_user, source_branch)

        raise_error t('repo.repository.branch_not_push') unless allow
      end

      def readonly_validate!
        return unless source_repo.paid_team_and_can_readonly?
        exist_readonly_items = source_repo.readonly_items_under_branch(source_branch)
        return if exist_readonly_items.blank?

        conflicts.files.each do |file|
          if ReadonlyItem.path_readonly?(exist_readonly_items, file.our_path)
            raise_error t('repo.repository.not_allowed_modify_readonly', path: file.our_path)
          end
        end
      end

      def branches_validate!
        raise_error t('pull_request.conflict.source_branch_miss') if source_repo.repository.branch_names.exclude?(source_branch)
        raise_error t('pull_request.conflict.target_branch_miss') if target_repo.repository.branch_names.exclude?(target_branch)
      end

      def can_be_resolved_in_ui?
        return @can_be_resolved_in_ui if defined?(@can_be_resolved_in_ui)

        @can_be_resolved_in_ui = conflicts.can_be_resolved_in_ui?
      end

      def conflicts_validate!
        raise_error t('pull_request.conflict.non_reslove') unless can_be_resolved_in_ui?
      end

      def conflicts
        @conflicts ||= Gitskiff::Conflict::FileCollection.new(pull_request)
      end
    end
  end
end
