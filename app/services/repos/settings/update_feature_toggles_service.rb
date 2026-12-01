# frozen_string_literal: true

module Repos
  module Settings
    class UpdateFeatureTogglesService < Service::RepoBase
      AC = OperateLogs::ActionCode

      TOGGLE_MAP = {
        squash_enabled:             AC::REPO_TOGGLE_SQUASH,
        rebase_enabled:             AC::REPO_TOGGLE_REBASE,
        pr_enabled:                 AC::REPO_TOGGLE_PR,
        wiki_enabled:               AC::REPO_TOGGLE_WIKI,
        issue_enabled:              AC::REPO_TOGGLE_ISSUE,
        forbid_force_push:          AC::REPO_TOGGLE_FORBID_PUSH,
        readonly_enabled:           AC::REPO_TOGGLE_READONLY_FILES,
        web_edit_enabled:           AC::REPO_TOGGLE_WEB_EDIT,
        commit_ticket_link_enabled: AC::REPO_TOGGLE_COMMIT_TICKET_LINK,
        outdate_pr_rereview:        AC::REPO_TOGGLE_PR_REREVIEW
      }.freeze

      def call
        if params.key?(:commit_ticket_link_enabled) && !repo.team_scoped?
          return error(I18n.t('repos.settings.features.commit_ticket_link_team_only'))
        end

        changes = extract_changes
        return success if changes.empty?

        ActiveRecord::Base.transaction do
          repo.assign_attributes(changes.transform_values { |v| v[:new] })
          repo.save!
          write_toggle_logs(changes)
        end
        refresh_open_pull_requests if changes.key?(:outdate_pr_rereview)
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

      # Verdicts are computed, so the toggle applies at once to open pull
      # requests: on, reviews of an older head stop counting; off, they count
      # again. Their cached check_state follows (like a protection policy change).
      def refresh_open_pull_requests
        repo.pull_requests.active.find_each(&:sync_check_state!)
      rescue => e
        Gitskiff::AppLogger.error("#{self.class.name}#refresh_open_pull_requests error: #{e.message}")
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
