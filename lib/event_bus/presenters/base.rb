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
          'Someone'
      end

      def actor_url = payload.dig('actor', 'url')
      def team_name = payload.dig('team', 'name')
      def team_url  = payload.dig('team', 'url')

      def t(key, **vars)
        I18n.t("event_bus.presentation.#{key}", **vars)
      end

      def build_url = subject['url']

      def build_title   = raise(NotImplementedError, "#{self.class}#build_title")
      def build_body_md = raise(NotImplementedError, "#{self.class}#build_body_md")
    end
  end
end
