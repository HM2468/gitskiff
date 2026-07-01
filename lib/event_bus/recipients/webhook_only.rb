# frozen_string_literal: true

module EventBus
  module Recipients
    # Webhook-only events have no User recipients — the fanout loop for
    # database/email channels is skipped entirely because default_channels
    # contains only "webhook".  This resolver must still return an empty array
    # so RouteResolver can drive the webhook target lookup independently.
    class WebhookOnly < Base
      def call
        []
      end
    end
  end
end
