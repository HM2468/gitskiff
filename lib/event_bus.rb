# frozen_string_literal: true

module EventBus
  def self.publish(event_key, actor:, subject:, team: nil, sprint: nil, metadata: {})
    Publisher.call(
      event_key:,
      actor:,
      subject:,
      team:,
      sprint:,
      metadata:
    )
  end
end
