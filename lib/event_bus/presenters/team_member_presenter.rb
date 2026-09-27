# frozen_string_literal: true

module EventBus
  module Presenters
    class TeamMemberPresenter < Base
      private

      def build_title
        case event_key
        when 'team.member_added'
          t('team.member_added', actor: actor_name, team: team_name, member: member_name)
        when 'team.member_removed'
          t('team.member_removed', member: member_name, team: team_name)
        when 'team.member_role_changed'
          t('team.member_role_changed', member: member_name, team: team_name)
        else
          t('team.member_changed', member: member_name, team: team_name)
        end
      end

      def build_body_md
        lines = []
        lines << "**#{t('team.label')}: [#{team_name}](#{team_url})**"
        lines << ''
        lines << "- **#{t('field.actor')}**: #{actor_name}"
        lines << "- **#{t('team.member')}**: #{member_name}"
        lines << "- **#{t('field.time')}**: #{occurred_label}"
        lines.join("\n")
      end

      def build_url = team_url

      def member_name
        subject.dig('member_user', 'name').presence ||
          subject.dig('member_user', 'username') ||
          'Unknown'
      end
    end
  end
end
