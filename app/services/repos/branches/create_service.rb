# frozen_string_literal: true

module Repos
  module Branches
    # Creates a new git branch in the repository.
    #
    # Validates branch name format, uniqueness, push rules, and starting-point
    # existence before writing to Gitaly. Optionally records the branch in the
    # database and initialises protection status.
    #
    # Usage:
    #   result = Repos::Branches::CreateService.new(
    #     repo, current_user,
    #     branch_name: 'feature/my-feature',
    #     ref:         'main'
    #   ).call
    #   result.success?             # => true
    #   result.payload[:branch]     # => Gitskiff::Git::Branch
    class CreateService < Service::RepoBase
      include Validatable

      # Allow a different repository to supply the starting commit (cross-repo branch).
      attr_writer :ref_repo

      authorize :push_code, on: -> { repo }
      validate  :branch_name_format_valid?
      validate  :branch_name_not_taken?
      validate  :branch_rule_compliant?
      validate  :ref_repo_exists?
      validate  :ref_exists?

      def initialize(repo, current_user, branch_name:, ref:,
                     ref_repo_id: nil, skip_db_record: false,
                     create_protected_branch: true, remark: nil, user_id: nil)
        super(repo, current_user)
        @branch_name             = branch_name
        @ref                     = ref
        @ref_repo                = ref_repo_id ? Repo.find_by(id: ref_repo_id) : repo
        @skip_db_record          = skip_db_record
        @create_protected_branch = create_protected_branch
        @remark                  = remark
        @user_id                 = user_id || current_user&.id
      end

      def call
        ServiceResponse.wrap do
          validate!
          new_branch = add_branch!
          record_branch(new_branch) unless @skip_db_record
          init_protection(@branch_name) if @create_protected_branch
          Event.create_ref_event(repo, current_user, new_branch, 'add')
          success(payload: { branch: new_branch })
        end
      end

      private

      def add_branch!
        if cross_repo?
          # Fetch the commit from the source repo into this repo via internal fetch.
          repository.raw_repository.fetch_internal(
            @ref_repo.repository.raw_repository,
            refmaps: [ "#{@commit.id}:refs/heads/#{@branch_name}" ],
            no_tags: true
          )
          repository.find_branch(@branch_name)
        else
          repository.add_branch(@branch_name, current_user, @commit.id)
        end.tap do |b|
          raise Service::Error.new(git_conflict_message, http_status: 422) if b.blank?
        end
      end

      def record_branch(new_branch)
        Branch.add_or_recovery_by!(repo, @user_id, @branch_name, @commit, remark: @remark)
      end

      # Apply the default protection level inferred from repo protection rules.
      def init_protection(branch_name)
        pb = repo.protected_branches.find_or_create_by(name: branch_name)
        pb.branch_type = ProtectedBranch::PB_TYPE_PROTECTED
        pb.save if pb.current_protection_rule.present?
      end

      def cross_repo?
        @ref_repo.id != repo.id
      end

      # ---------- validation methods ----------

      def branch_name_format_valid?
        if @branch_name.bytesize > Gitskiff::Git::Branch::NAME_MAX_LENGTH
          raise Service::ValidationError, I18n.t('repos.branches.errors.name_too_long')
        end

        unless Gitskiff::GitRefValidator.validate(@branch_name)
          raise Service::ValidationError, I18n.t('repos.branches.errors.name_invalid')
        end
      end

      def branch_name_not_taken?
        if repository.branch_exists?(@branch_name)
          raise Service::ConflictError, I18n.t('repos.branches.errors.already_exists')
        end

        if repo.branches.without_deleted.exists?(name: @branch_name)
          raise Service::ConflictError, I18n.t('repos.branches.errors.already_exists')
        end
      end

      def branch_rule_compliant?
        unless repo.match_branch_rule?(current_user, @branch_name)
          raise Service::ValidationError, I18n.t('repos.branches.errors.rule_violation')
        end
      end

      def ref_repo_exists?
        raise Service::NotFoundError, I18n.t('repos.branches.errors.ref_repo_not_found') if @ref_repo.blank?
      end

      def ref_exists?
        @commit = @ref_repo.repository.commit(@ref)
        raise Service::NotFoundError, I18n.t('repos.branches.errors.ref_not_found') if @ref.blank? || @commit.blank?
      end

      # Build a descriptive message when Gitaly fails due to path/directory conflicts.
      def git_conflict_message
        if (blocker = repository.branch_names.find { |n| @branch_name.start_with?("#{n}/") })
          I18n.t('repos.branches.errors.create_blocked_by_file', branch: @branch_name, blocker:)
        elsif (blocker = repository.branch_names.find { |n| n.start_with?("#{@branch_name}/") })
          I18n.t('repos.branches.errors.create_blocked_by_dir', branch: @branch_name, blocker:)
        else
          I18n.t('repos.branches.errors.create_failed')
        end
      end
    end
  end
end
