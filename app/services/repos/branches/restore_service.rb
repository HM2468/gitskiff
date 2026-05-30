# frozen_string_literal: true

module Repos
  module Branches
    # Restores a previously soft-deleted branch from the database records.
    #
    # Validates the branch name, locates the deleted Branch record, re-creates
    # the git ref at the original commit, and un-deletes the database row.
    # Optionally renames the branch on restore via the :new_name option.
    #
    # Usage:
    #   result = Repos::Branches::RestoreService.new(
    #     repo, current_user,
    #     branch_name: 'fix/old-fix',
    #     ref:         'abc123'
    #   ).call
    #   result.success?           # => true
    #   result.payload[:branch]   # => Gitskiff::Git::Branch
    class RestoreService < Service::RepoBase
      include Validatable

      authorize :push_code, on: -> { repo }
      validate  :branch_name_format_valid?
      validate  :branch_name_not_taken?
      validate  :branch_rule_compliant?
      validate  :ref_exists?
      validate  :deleted_record_exists?

      def initialize(repo, current_user, branch_name:, ref:, new_name: nil, branch_type: nil)
        super(repo, current_user)
        @branch_name  = branch_name
        @ref          = ref
        # Support optional rename-on-restore; fall back to original name.
        @new_name     = new_name.presence || branch_name
        @branch_type  = branch_type
      end

      def call
        ServiceResponse.wrap do
          validate!
          new_branch = add_branch!
          restore_db_record(new_branch)
          init_protection
          Event.create_ref_event(repo, current_user, new_branch, 'add')
          success(payload: { branch: new_branch })
        end
      end

      private

      def add_branch!
        repository.add_branch(@new_name, current_user, @commit.id).tap do |b|
          raise Service::Error.new(I18n.t('repos.branches.errors.create_failed'), http_status: 422) if b.blank?
        end
      end

      def restore_db_record(new_branch)
        @deleted_branch.update!(
          name:       @new_name,
          deleted_at: nil,
          commit_sha: @commit.id,
          user_id:    current_user.id
        )
      end

      def init_protection
        # Prefer the protection type that existed before deletion; fall back to PB_TYPE_ALL.
        effective_type = @branch_type ||
                         repo.protected_branches.find_by(name: @branch_name)&.branch_type ||
                         ::ProtectedBranch::PB_TYPE_ALL

        return unless [ ::ProtectedBranch::PB_TYPE_PROTECTED,
                       ::ProtectedBranch::PB_TYPE_READONLY ].include?(effective_type)

        pb = repo.protected_branches.find_or_initialize_by(name: @new_name)
        pb.branch_type = effective_type
        pb.save!
      end

      # ---------- validation methods ----------

      def branch_name_format_valid?
        if @new_name.bytesize > Gitskiff::Git::Branch::NAME_MAX_LENGTH
          raise Service::ValidationError, I18n.t('repos.branches.errors.name_too_long')
        end

        unless Gitskiff::GitRefValidator.validate(@new_name)
          raise Service::ValidationError, I18n.t('repos.branches.errors.name_invalid')
        end
      end

      def branch_name_not_taken?
        if repository.branch_exists?(@new_name)
          raise Service::ConflictError, I18n.t('repos.branches.errors.already_exists')
        end

        if repo.branches.without_deleted.exists?(name: @new_name)
          raise Service::ConflictError, I18n.t('repos.branches.errors.already_exists')
        end
      end

      def branch_rule_compliant?
        unless repo.match_branch_rule?(current_user, @new_name)
          raise Service::ValidationError, I18n.t('repos.branches.errors.rule_violation')
        end
      end

      def ref_exists?
        @commit = repository.commit(@ref)
        raise Service::NotFoundError, I18n.t('repos.branches.errors.ref_not_found') if @ref.blank? || @commit.blank?
      end

      def deleted_record_exists?
        @deleted_branch = repo.branches.only_deleted.find_by(name: @branch_name, commit_sha: @commit&.id)
        if @deleted_branch.blank?
          raise Service::NotFoundError, I18n.t('repos.branches.errors.deleted_not_found', name: @branch_name)
        end
      end
    end
  end
end
