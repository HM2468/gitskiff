# frozen_string_literal: true

module EventBus
  module Presenters
    class PullRequestPresenter < Base
      private

      def build_title
        case event_key
        when 'pull_request.created'
          t('pull_request.created', actor: actor_name, iid: subject['iid'], title: subject['title'])
        when 'pull_request.merged'
          t('pull_request.merged', actor: actor_name, iid: subject['iid'])
        when 'pull_request.closed'
          t('pull_request.closed', actor: actor_name, iid: subject['iid'])
        when 'pull_request.reopened'
          t('pull_request.reopened', actor: actor_name, iid: subject['iid'])
        # 'pull_request.assigned' kept for rows persisted before the event was
        # merged into review_requested
        when 'pull_request.assigned', 'pull_request.review_requested'
          t('pull_request.review_requested', actor: actor_name, iid: subject['iid'])
        when 'pull_request.recheck_requested'
          t('pull_request.recheck_requested', actor: actor_name, iid: subject['iid'])
        else
          super
        end
      end

      def build_body_md
        lines = []
        lines << "**PR [!#{subject['iid']}: #{subject['title']}](#{subject['url']})**"
        lines << ''
        lines << "- **#{t('field.state')}**: #{t("pr_state.#{subject['state']}", default: subject['state'].to_s)}"
        lines << "- **#{t('field.actor')}**: [#{actor_name}](#{actor_url})"
        lines << "- **#{t('pr.branch')}**: `#{subject['source_branch']}` → `#{subject['target_branch']}`"
        lines << "- **#{t('field.time')}**: #{occurred_label}"
        lines.join("\n")
      end
    end
  end
end
