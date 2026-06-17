# frozen_string_literal: true

module Repos
  module Branches
    # Updates branch metadata: protection type, remark, or name (rename).
    #
    # Rename is a create-then-destroy operation:
    #   1. Create the new branch at the current HEAD via Repos::Branches::CreateService
    #   2. Destroy the old branch via Repos::Branches::DestroyService
    #
    # Usage:
    #   result = Repos::Branches::UpdateService.new(repo, current_user, branch_name: 'main').call(
    #     type:     'protected',
    #     remark:   'Release branch',
    #     new_name: 'release/v2'   # optional rename
    #   )
    #   result.success?           # => true
    #   result.payload[:branch]   # => Gitskiff::Git::Branch
    class UpdateService < Service::RepoBase
      def initialize(repo, current_user, branch_name:)
        super(repo, current_user)
        @branch_name = branch_name
      end

      def call(options = {})
        ServiceResponse.wrap do
          validate_branch_exists!
          validate_type!(options[:type]) if options[:type].present?
          validate_rename!(options[:new_name]) if options[:new_name].present?

          branch = if rename?(options[:new_name])
                     rename!(options[:new_name], options.slice(:type, :remark))
                   else
                     update_type!(options[:type]) if options[:type].present?
                     update_remark!(options[:remark]) unless options[:remark].nil?
                     repository.find_branch(@branch_name)
                   end

          success(payload: { branch: })
        end
      end

      private

      def rename?(new_name)
        new_name.present? && new_name != @branch_name
      end

      def rename!(new_name, options)
        old_sql_branch = repo.branches.find_by(name: @branch_name)

        create_result = Repos::Branches::CreateService.new(
          repo, current_user,
          branch_name: new_name,
          ref:         @branch_name,
          user_id:     old_sql_branch&.user_id,
          remark:      options[:remark],
          create_protected_branch: false
        ).call

        raise Service::Error.new(create_result.message, http_status: 422) unless create_result.success?

        destroy_result = Repos::Branches::DestroyService.new(
          repo, current_user,
          branch_name:    @branch_name,
          skip_db_record: true
        ).call

        raise Service::Error.new(destroy_result.message, http_status: 422) unless destroy_result.success?

        old_sql_branch&.destroy

        # Apply type after rename if provided.
        if options[:type].present?
          pb = repo.protected_branches.find_or_initialize_by(name: new_name)
          pb.branch_type = options[:type]
          pb.save!
        end

        create_result.payload[:branch]
      end

      def update_type!(branch_type)
        pb = protected_branch || repo.protected_branches.new(name: @branch_name)
        pb.branch_type = branch_type
        pb.save!
      end

      def update_remark!(remark)
        branch = repo.branches.find_or_initialize_by(name: @branch_name)
        branch.remark = remark
        branch.save!
      end

      # ---------- validation ----------

      def validate_branch_exists!
        unless repository.branch_exists?(@branch_name)
          raise Service::NotFoundError, I18n.t('repos.branches.errors.not_found')
        end
      end

      def validate_type!(branch_type)
        unless ProtectedBranch.branch_type.values.include?(branch_type.to_s)
          raise Service::ValidationError, I18n.t('repos.branches.errors.invalid_type')
        end

        return unless protected_branch&.branch_type_protected? &&
                      protected_branch.branch_type.to_s != branch_type.to_s

        # Changing away from protected is blocked when a wildcard rule covers the branch.
        if (rule = protection_rule)
          raise Service::ForbiddenStateError,
                I18n.t('repos.branches.errors.type_blocked_by_rule', rule: rule.wildcard)
        end
      end

      def validate_rename!(new_name)
        return if new_name == @branch_name

        if repo.branches.without_deleted.exists?(name: new_name) ||
           repository.find_branch(new_name)
          raise Service::ConflictError, I18n.t('repos.branches.errors.already_exists')
        end

        unless Gitskiff::GitRefValidator.validate(new_name)
          raise Service::ValidationError, I18n.t('repos.branches.errors.name_invalid')
        end

        pb = repo.branches.find_by(name: @branch_name)&.protected_branch
        if pb&.branch_type_readonly?
          raise Service::ForbiddenStateError, I18n.t('repos.branches.errors.cannot_rename_readonly')
        end
        if pb&.branch_type_protected?
          raise Service::ForbiddenStateError, I18n.t('repos.branches.errors.cannot_rename_protected')
        end

        unless repo.match_branch_rule?(current_user, new_name)
          raise Service::ValidationError, I18n.t('repos.branches.errors.rule_violation')
        end
      end

      def protected_branch
        @protected_branch ||= repo.fetch_protected_branch_by_name(@branch_name)
      end

      def protection_rule
        @protection_rule ||= repo.protection_rules.find { |rule| rule =~ @branch_name }
      end
    end
  end
end
