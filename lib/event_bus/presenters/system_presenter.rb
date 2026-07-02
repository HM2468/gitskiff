# frozen_string_literal: true

module EventBus
  module Presenters
    class SystemPresenter < Base
      private

      def build_title
        case event_key
        when 'system.ssh_key_added'               then t('system.ssh_key_added', title: subject['title'])
        when 'system.notice'                       then metadata['content'].to_s
        when 'system.namespace_path_changed'       then t('system.namespace_path_changed')
        when 'system.team_destroyed'               then t('system.team_destroyed', team: team_name)
        when 'system.team_created'                 then t('system.team_created', team: team_name)
        when 'system.email_binding'                then t('system.email_binding')
        when 'system.access_token_created'         then t('system.access_token_created')
        when 'system.access_token_regenerated'     then t('system.access_token_regenerated')
        when 'system.access_token_scopes_changed'  then t('system.access_token_scopes_changed')
        when 'system.user_password_reset'          then t('system.user_password_reset')
        when 'system.repo_moved'                   then t('system.repo_moved')
        else event_key
        end
      end

      def build_body_md
        lines = [ "**#{build_title}**", '' ]
        lines << "- **#{t('field.time')}**: #{occurred_at}"
        lines << "- **#{t('field.actor')}**: #{actor_name}" if payload['actor']
        extra = metadata['content']
        lines << '' << extra if extra.present?
        lines.join("\n")
      end

      def build_url = nil
    end
  end
end
