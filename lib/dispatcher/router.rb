# frozen_string_literal: true

module Dispatcher
  class Router
    CHANNELS = {
      'database'    => 'Dispatcher::Channels::Database',
      'email'       => 'Dispatcher::Channels::Email',
      'webhook'     => 'Dispatcher::Channels::Webhook',
      'feishu'      => 'Dispatcher::Channels::Feishu',
      'slack'       => 'Dispatcher::Channels::Slack',
      'wechat_work' => 'Dispatcher::Channels::WechatWork',
      'dingtalk'    => 'Dispatcher::Channels::DingTalk'
    }.freeze

    USER_CHANNELS = %w[database email].freeze
    TEAM_CHANNELS = %w[feishu slack wechat_work dingtalk].freeze

    UnknownChannelError = Class.new(StandardError)

    def self.deliver!(delivery)
      channel_class = CHANNELS.fetch(delivery.channel) do
        raise UnknownChannelError, "Unknown channel: #{delivery.channel}"
      end

      locale = resolve_locale(delivery)

      I18n.with_locale(locale) do
        presentation = build_presentation(delivery.payload)
        localized = LocalizedDelivery.new(delivery, presentation)
        channel_class.constantize.new(localized).deliver!
      end
    end

    private

    def self.resolve_locale(delivery)
      if USER_CHANNELS.include?(delivery.channel) && delivery.recipient.is_a?(User)
        Users::LocaleService.new(delivery.recipient.id).get.to_sym
      elsif TEAM_CHANNELS.include?(delivery.channel)
        team_locale(delivery)
      else
        I18n.default_locale
      end
    end

    def self.team_locale(delivery)
      team_info = delivery.notify_event&.team&.team_info
      locale    = team_info&.default_locale.presence
      return locale.to_sym if locale && Users::LocaleService::AVAILABLE_LOCALES.include?(locale)
      I18n.default_locale
    end

    # Rebuilds the presentation hash inside the current I18n.with_locale block
    # so all t() calls in Presenters use the correct locale.
    def self.build_presentation(payload)
      definition = EventBus::Registry.fetch(payload['event'])
      return nil unless definition

      presenter_class = resolve_presenter(definition[:serializer])
      return nil unless presenter_class

      presenter_class.new(payload).call
    rescue => e
      Gitskiff::AppLogger.warn "Dispatcher::Router presentation build failed for '#{payload['event']}': #{e.message}"
      payload['presentation']
    end

    def self.resolve_presenter(serializer_class_name)
      presenter_name = serializer_class_name
        .sub('Serializers', 'Presenters')
        .sub('Serializer', 'Presenter')
      presenter_name.safe_constantize
    end
  end
end
