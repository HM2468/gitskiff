# frozen_string_literal: true

module Repos
  module Settings
    class UpdateBasicService < Service::RepoBase
      PERMITTED = %i[name path description default_branch].freeze

      def call
        attrs = params.slice(*PERMITTED).reject { |_, v| v.nil? }
        return error('No changes') if attrs.blank?

        repo.assign_attributes(attrs)
        return error(repo.errors.full_messages.join(', ')) unless repo.valid?

        ActiveRecord::Base.transaction do
          if attrs.key?(:default_branch) && repo.default_branch_changed? && repo.repository.exists?
            repo.update_default_branch(attrs[:default_branch])
          end
          repo.save!
          write_change_logs
        end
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
