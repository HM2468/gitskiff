# frozen_string_literal: true

module Repos
  module Settings
    class UpdateBasicService < Service::RepoBase
      PERMITTED = %i[name path description default_branch].freeze

      def call
        attrs = params.slice(*PERMITTED).reject { |_, v| v.nil? }
        attrs.delete(:default_branch) if attrs[:default_branch].blank?
        return error('No changes') if attrs.blank?

        branch = attrs[:default_branch]
        refresh_branch = false
        repo.with_lock do
          repo.assign_attributes(attrs)
          repo.save!
          write_change_logs

          if branch.present?
            git_repo = repo.repository
            refresh_branch = repo.saved_change_to_default_branch? || git_repo.raw_repository.default_branch != branch
            repo.write_default_branch_head!(branch) if refresh_branch
          end
        end
        repo.after_update_default_branch if refresh_branch
        success
      rescue => e
        error(e.message)
      end

      private

      AC = OperateLogs::ActionCode

      FIELD_CODE_MAP = {
        name:           AC::REPO_CHANGE_NAME,
        path:           AC::REPO_CHANGE_PATH,
        description:    AC::REPO_CHANGE_DESCRIPTION,
        default_branch: AC::REPO_CHANGE_DEFAULT_BRANCH
      }.freeze

      def write_change_logs
        FIELD_CODE_MAP.each do |field, code|
          next unless repo.saved_change_to_attribute?(field)
          before, after = repo.saved_change_to_attribute(field)
          OperateLogs::Writers.record(
            repo, user: current_user, action: code,
            before_change_value: before.to_s,
            after_change_value:  after.to_s
          )
        end
      end
    end
  end
end
