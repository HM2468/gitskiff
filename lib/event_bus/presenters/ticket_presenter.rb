# frozen_string_literal: true

module EventBus
  module Presenters
    class TicketPresenter < Base
      private

      def build_title
        case event_key
        when 'ticket.created'
          t('ticket.created', actor: actor_name, type: type_name, ident:, title: subject['title'])
        when 'ticket.assigned'
          t('ticket.assigned', actor: actor_name, type: type_name, ident:)
        when 'ticket.state_changed'
          t('ticket.state_changed', actor: actor_name, type: type_name, ident:, state: subject['state_name'])
        when 'ticket.collaborator_added'
          t('ticket.collaborator_added', actor: actor_name, type: type_name, ident:)
        else
          super
        end
      end

      def build_body_md
        lines = []
        lines << "**#{type_name} [\\##{ident}: #{subject['title']}](#{subject['url']})**"
        lines << ''
        lines << "- **#{t('field.state')}**: #{subject['state_name']}"
        lines << "- **#{t('field.actor')}**: [#{actor_name}](#{actor_url})"
        lines << "- **#{t('field.time')}**: #{occurred_label}"
        lines << "- **#{t('field.assignee')}**: #{subject.dig('assignee', 'name')}" if subject['assignee']
        lines.join("\n")
      end

      def ident     = subject['ident']
      def type_name = subject['type_name']
    end
  end
end
