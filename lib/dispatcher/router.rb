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

    UnknownChannelError = Class.new(StandardError)

    def self.deliver!(delivery)
      channel_class_name = CHANNELS.fetch(delivery.channel) do
        raise UnknownChannelError, "Unknown channel: #{delivery.channel}"
      end
      channel_class_name.constantize.new(delivery).deliver!
    end
  end
end
