# frozen_string_literal: true

module Dispatcher
  module Channels
    class WechatWork < ImBase
      private

      def build_body(text) = { msgtype: 'text', text: { content: text } }
    end
  end
end
