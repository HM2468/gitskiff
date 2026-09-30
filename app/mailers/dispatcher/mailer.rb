# frozen_string_literal: true

module Dispatcher
  class Mailer < ApplicationMailer
    include AbstractController::Callbacks

    helper TicketsHelper

    layout 'notification_mailer'

    TEMPLATE_PATH = 'dispatcher/mailer'

    # Historical event keys that share another event's template
    TEMPLATE_ALIASES = { 'pull_request.assigned' => 'pull_request.review_requested' }.freeze

    def event_notification
      @recipient    = params[:recipient]
      @presentation = params[:presentation]
      @event_key    = params[:event_key]
      @title        = @presentation['title']
      @body_md      = @presentation['body_md']
      @url          = @presentation['url']
      @settings_url = profile_notifications_url(@recipient.username)
      set_unsubscribe_link
      mail(
        to:            @recipient.email,
        subject:       "[#{SITE_NAME}] #{@title}",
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

    # RFC 8058 one-click unsubscribe; locked (must-send) events get no link
    def set_unsubscribe_link
      return unless EventBus::Preferences::UnsubscribeToken.available?(@event_key)

      token = EventBus::Preferences::UnsubscribeToken.generate(@recipient, @event_key)
      @unsubscribe_url = notification_unsubscribe_url(token)
      headers['List-Unsubscribe']      = "<#{@unsubscribe_url}>"
      headers['List-Unsubscribe-Post'] = 'List-Unsubscribe=One-Click'
    end
  end
end
