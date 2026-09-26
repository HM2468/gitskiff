# frozen_string_literal: true

module EventBus
  module Presenters
    class RepoPushPresenter < Base
      COMMIT_LINES = 10

      private

      def build_title
        if subject['deleted']
          t('push.deleted', actor: actor_name, ref: short_ref, repo: repo_name)
        elsif event_key == 'repo.push_tag'
          t('push.tag', actor: actor_name, ref: short_ref, repo: repo_name)
        else
          t('push.code', actor: actor_name, count: subject['total_count'].to_i, ref: short_ref, repo: repo_name)
        end
      end

      def build_body_md
        lines = Array(subject['commits']).first(COMMIT_LINES).map do |c|
          "- [`#{c['id'].to_s.first(8)}`](#{c['url']}) #{c['message'].to_s.lines.first&.strip}"
        end
        lines << '' if lines.any?
        lines.concat(common_lines)
        lines.join("\n")
      end

      def build_url = subject.dig('repo', 'url')

      def short_ref = subject['ref'].to_s.delete_prefix('refs/heads/').delete_prefix('refs/tags/')
    end
  end
end
