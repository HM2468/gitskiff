# frozen_string_literal: true

module EventBus
  def self.publish(event_key, actor:, subject:, team: nil, sprint: nil, metadata: {})
    Publisher.call(
      event_key: event_key,
      actor: actor,
      subject: subject,
      team: team,
      sprint: sprint,
      metadata: metadata
    )
  end
end
