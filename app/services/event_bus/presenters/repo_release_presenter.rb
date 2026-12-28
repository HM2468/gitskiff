# frozen_string_literal: true

module EventBus
  module Presenters
    class RepoReleasePresenter < Base
      private

      def build_title
        t('release.created', actor: actor_name, tag: subject['tag'], repo: repo_name)
      end

      def build_body_md
        lines = []
        lines << "**#{subject['title'].presence || subject['tag']}**"
        lines << ''
        lines << quote(subject['body']) if subject['body'].present?
        lines << '' if subject['body'].present?
        lines.concat(common_lines)
        lines.join("\n")
      end

      def build_url = subject.dig('repo', 'url')
    end
  end
end
