# frozen_string_literal: true

module EventBus
  module Presenters
    class Base
      def initialize(payload)
        @payload = payload
      end

      def call
        {
          'title'   => build_title,
          'body_md' => build_body_md,
          'url'     => build_url
        }
      end

      private

      attr_reader :payload

      def event_key   = payload['event']
      def occurred_at = payload['occurred_at']
      def subject     = payload['subject'] || {}
      def metadata    = payload['metadata'] || {}

      def actor_name
        payload.dig('actor', 'name').presence ||
          payload.dig('actor', 'username').presence ||
          t('someone')
      end

      # Readable local time instead of the raw ISO-8601 string
      def occurred_label
        Time.zone.parse(occurred_at.to_s)&.strftime('%Y-%m-%d %H:%M') || occurred_at
      rescue ArgumentError
        occurred_at
      end

      def actor_url = payload.dig('actor', 'url')
      def team_name = payload.dig('team', 'name')
      def team_url  = payload.dig('team', 'url')

      def t(key, **vars)
        I18n.t("event_bus.presentation.#{key}", **vars)
      end

      def build_url = subject['url']

      # Generic fallbacks so every event renders; subclasses override per event.
      def build_title
        t('generic', actor: actor_name, event: event_label)
      end

      def build_body_md
        lines = []
        lines << "**[#{subject_label}](#{build_url})**" if subject_label.present? && build_url.present?
        lines << '' if lines.any?
        lines.concat(common_lines)
        lines.join("\n")
      end

      def common_lines
        lines = []
        lines << "- **#{t('field.actor')}**: #{actor_url ? "[#{actor_name}](#{actor_url})" : actor_name}"
        lines << "- **#{t('team.label')}**: #{team_url ? "[#{team_name}](#{team_url})" : team_name}" if team_name
        lines << "- **#{t('field.time')}**: #{occurred_label}"
        lines
      end

      def subject_label = subject['title'].presence || subject['name']

      def event_label
        Registry.fetch(event_key) ? Registry.label(event_key) : event_key.to_s
      end

      def repo_name = subject.dig('repo', 'name_with_namespace') || subject.dig('repo', 'name')

      # Markdown blockquote of user text, capped to keep mails / IM cards short
      def quote(text, limit: 500)
        text.to_s.truncate(limit).lines.map { |l| "> #{l.chomp}" }.join("\n")
      end
    end
  end
end
