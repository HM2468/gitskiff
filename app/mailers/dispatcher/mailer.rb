# frozen_string_literal: true

module Dispatcher
  class Mailer < ApplicationMailer
    include AbstractController::Callbacks

    helper TicketsHelper

    layout 'notification_mailer'

    TEMPLATE_PATH = 'dispatcher/mailer'

    # Historical event keys that share another event's template
    TEMPLATE_ALIASES = { 'pull_request.assigned'  => 'pull_request.review_requested',
                         'comment.mentions_added' => 'comment.created' }.freeze

    def event_notification
      @recipient    = params[:recipient]
      @presentation = params[:presentation]
      @event_key    = params[:event_key]
      @title        = @presentation['title']
      @body_md      = @presentation['body_md']
      @url          = @presentation['url']
      @settings_url = profile_notifications_url(@recipient.username)
      set_unsubscribe_link
      set_thread_headers
      mail(
        to:            params[:to].presence || @recipient.email,
        subject:       "[#{ApplicationMailer.site_name}] #{@title}",
        template_path: TEMPLATE_PATH,
        template_name: resolve_template
      )
    end

    private

    # events/<category>/<action> → events/<category>/default → generic event_notification
    def resolve_template
      category, action = TEMPLATE_ALIASES.fetch(@event_key, @event_key).to_s.split('.', 2)
      [ "events/#{category}/#{action}", "events/#{category}/default" ]
        .find { |name| template_pair?(name) } || 'event_notification'
    end

    # Both parts must exist, otherwise a half-added template would silently drop one
    def template_pair?(name)
      %i[html text].all? do |format|
        lookup_context.exists?(name, [ TEMPLATE_PATH ], false, [], formats: [ format ])
      end
    end

    # RFC 8058 one-click unsubscribe; locked (must-send) events get no link. It
    # switches off the preference that governs the event (its preference_key).
    def set_unsubscribe_link
      key = EventBus::Registry.fetch(@event_key)&.dig(:preference_key) || @event_key
      return unless EventBus::Preferences::UnsubscribeToken.available?(key)

      token = EventBus::Preferences::UnsubscribeToken.generate(@recipient, key)
      @unsubscribe_url = notification_unsubscribe_url(token)
      headers['List-Unsubscribe']      = "<#{@unsubscribe_url}>"
      headers['List-Unsubscribe-Post'] = 'List-Unsubscribe=One-Click'
    end

    # Message-ID is stable per delivery, so a retried send is the same message.
    # Mails of one thread (params[:thread], e.g. "ticket-12") all reference the
    # same root id, which mail clients group by. List-Id (RFC 2919) is one list
    # per repo, so users can filter by repo; events outside a repo share one.
    def set_thread_headers
      domain = Settings.gitskiff.host
      headers['Message-ID'] = "<notification-#{params[:delivery_id]}@#{domain}>" if params[:delivery_id]
      if params[:thread].present?
        root = "<#{params[:thread]}@#{domain}>"
        headers['In-Reply-To'] = root
        headers['References']  = root
      end
      headers['List-Id'] = "<#{list_label}.#{domain}>"
    end

    # "owner/repo" → "repo.owner", the List-Id convention; dot-atom safe
    def list_label
      parts = params[:list].to_s.split('/').reverse.map { |p| p.downcase.gsub(/[^a-z0-9-]+/, '-') }
      parts.reject(&:blank?).presence&.join('.') || 'notifications'
    end
  end
end
