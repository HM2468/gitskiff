# frozen_string_literal: true

module Repos
  module PullRequests
    module Conflicts
      # Base for conflict-resolution services.
      #
      # Validates that the PR is open, the repos exist, the current user has push
      # permission on the source branch, and that the conflicts can be resolved in
      # the UI before delegating to the subclass.
      class BaseService
        ValidationError = Class.new(Service::ValidationError)

        include Gitskiff::Routes.url_helpers, PunditCan, ::MarkupHelper

        attr_reader :current_user, :pull_request, :options

        delegate :t, to: :I18n
        delegate :encode!, :encode_binary, to: 'Gitskiff::EncodingHelper'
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
          validate_pr_open!
          validate_repos_present!
          validate_push_permission!
          validate_no_readonly_conflicts!
          validate_branches_exist!
          validate_resolvable_in_ui!
        end

        def validate_pr_open!
          raise_error t('pull_request.conflict.non_opened') unless pull_request.opened?
        end

        def validate_repos_present!
          raise_error t('pull_request.conflict.non_reslove') if target_repo.nil? || source_repo.nil?
        end

        def validate_push_permission!
          allowed = can?(current_user, :push_code, source_repo)

          if allowed && (pb = source_repo.fetch_protected_branch_by_name(source_branch))
            if pb.branch_type_readonly?
              allowed = false
            elsif pb.branch_type_protected?
              allowed = pb.really_protected_allow_push?(current_user)
            end
          end

          allowed &&= source_repo.match_branch_rule?(current_user, source_branch)
          raise_error t('repo.repository.branch_not_push') unless allowed
        end

        def validate_no_readonly_conflicts!
          return unless source_repo.paid_team_and_readonly_enabled?

          readonly = source_repo.readonly_items_under_branch(source_branch)
          return if readonly.blank?

          conflicts.files.each do |file|
            if ReadonlyItem.path_readonly?(readonly, file.our_path)
              raise_error t('repo.repository.not_allowed_modify_readonly', path: file.our_path)
            end
          end
        end

        def validate_branches_exist!
          raise_error t('pull_request.conflict.source_branch_miss') unless source_repo.repository.branch_names.include?(source_branch)
          raise_error t('pull_request.conflict.target_branch_miss') unless target_repo.repository.branch_names.include?(target_branch)
        end

        def validate_resolvable_in_ui!
          raise_error t('pull_request.conflict.non_reslove') unless conflicts.can_be_resolved_in_ui?
        end

        def conflicts
          @conflicts ||= Gitskiff::Conflict::FileCollection.new(pull_request)
        end
      end
    end
  end
end
