# frozen_string_literal: true

module EventBus
  module Presenters
    class SystemPresenter < Base
      private

      def build_title
        case event_key
        when 'system.ssh_key_added'               then t('system.ssh_key_added', title: subject['title'])
        when 'system.namespace_path_changed'       then t('system.namespace_path_changed')
        when 'system.team_destroyed'               then t('system.team_destroyed', team: team_name)
        when 'system.team_created'                 then t('system.team_created', team: team_name)
        when 'system.email_binding'                then email_binding_title
        when 'system.access_token_created'         then t('system.access_token_created')
        when 'system.oauth_app_authorized'         then t('system.oauth_app_authorized', app: metadata['app_name'])
        when 'system.user_password_reset'          then t('system.user_password_reset')
        when 'system.repo_moved'                   then t('system.repo_moved')
        when 'system.repo_backup_verify_failed'    then t('system.repo_backup_verify_failed', repo: metadata['repo'])
        else event_key
        end
      end

      def build_body_md
        lines = [ "**#{build_title}**", '' ]
        lines << "- **#{t('field.actor')}**: #{actor_name}" if payload['actor']
        lines << '' << t('system.email_binding_pending_body', site: ApplicationMailer.site_name) if email_binding_action == 'binding_email'
        extra = metadata['content']
        lines << '' << extra if extra.present?
        lines.join("\n")
      end

      # Only the confirmation mail of a new address links anywhere
      def build_url = event_key == 'system.email_binding' ? subject['url'] : nil

      def email_binding_action = metadata['action']

      def email_binding_title
        email = subject['email'] || Array(metadata['email_addresses']).first
        case email_binding_action
        when 'binding_email' then t('system.email_binding_pending', email:)
        when 'bound_email'   then t('system.email_binding_bound', email:)
        else                      t('system.email_binding_unbound', email:)
        end
      end
    end
  end
end
