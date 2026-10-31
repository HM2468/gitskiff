# frozen_string_literal: true

module Cicd
  module Schema
    # Job names and check keys; a check's full name is "<job>/<check>"
    NAME_PATTERN = /\A[a-z0-9][a-z0-9_.-]{0,63}\z/
    TRIGGER_EVENTS = %w[pull_request push].freeze
    MAX_CHECKS = 50

    # signing_secret signs outbound triggers; auth_token_secret, when set, is
    # sent as their Authorization: Bearer header
    CONFIG = JsonbFields::Schema.new(
      base_url: { type: :string, max: 2048 },
      signing_secret: { type: :secret },
      auth_token_secret: { type: :secret }
    )
    CHECK = JsonbFields::Schema.new(
      key: { type: :string, required: true, pattern: NAME_PATTERN },
      name: { type: :string, max: 255 }
    )
    REPO_CONFIG = JsonbFields::Schema.new(
      checks: { type: :array, of: CHECK, max_items: MAX_CHECKS, default: [] },
      events: { type: :array, of: :string, values: TRIGGER_EVENTS, max_items: TRIGGER_EVENTS.size,
                default: [ 'pull_request' ] },
      branch_filters: { type: :array, of: :string, max_items: 100 },
      job_params: :hash,
      timeout_minutes: { type: :integer, min: 1, maximum: 1440, default: 60 }
    )
    PAYLOAD = JsonbFields::Schema.new({}, allow_unknown: true)
  end
end
