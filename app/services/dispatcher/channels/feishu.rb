# frozen_string_literal: true

module Dispatcher
  module Channels
    class Feishu < ImBase
      private

      def build_body(text) = { msg_type: 'text', content: { text: } }
    end
  end
end
