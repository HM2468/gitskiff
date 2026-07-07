# frozen_string_literal: true

module Repos
  module Settings
    class UpdateFeatureTogglesService < Service::RepoBase
      AC = OperateLogs::ActionCode

      TOGGLE_MAP = {
        squash_enabled:         AC::REPO_TOGGLE_SQUASH,
        rebase_enabled:         AC::REPO_TOGGLE_REBASE,
        fork_enabled:           AC::REPO_TOGGLE_FORK,
        pr_enabled:             AC::REPO_TOGGLE_PR,
        wiki_enabled:           AC::REPO_TOGGLE_WIKI,
        issue_enabled:          AC::REPO_TOGGLE_ISSUE,
        forbid_force_push:      AC::REPO_TOGGLE_FORBID_PUSH,
        readonly_enabled:       AC::REPO_TOGGLE_READONLY_FILES,
        web_edit_enabled:       AC::REPO_TOGGLE_WEB_EDIT,
        pr_close_issue_enabled: AC::REPO_TOGGLE_PR_CLOSE_ISSUE,
      }.freeze

      def call
        changes = extract_changes
        return success if changes.empty?

        ActiveRecord::Base.transaction do
          repo.assign_attributes(changes.transform_values { |v| v[:new] })
          repo.save!
          write_toggle_logs(changes)
        end
        success
      rescue => e
        error(e.message)
      end

      private

      def extract_changes
        params.slice(*TOGGLE_MAP.keys).each_with_object({}) do |(field, raw_val), hash|
          new_val = ActiveModel::Type::Boolean.new.cast(raw_val)
          old_val = repo.public_send(field)
          hash[field] = { old: old_val, new: new_val } if new_val != old_val
        end
      end

      def write_toggle_logs(changes)
        changes.each do |field, vals|
          OperateLogs::Writers.record(
            repo, user: current_user, action: TOGGLE_MAP[field],
            before_change_value: vals[:old].to_s,
            after_change_value:  vals[:new].to_s
          )
        end
      end
    end
  end
end
