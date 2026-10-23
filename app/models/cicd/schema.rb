# frozen_string_literal: true

module Cicd
  module Schema
    CONFIG = JsonbFields::Schema.new(
      base_url: { type: :string, max: 2048 },
      credentials_ref: { type: :string, max: 1024 },
      api_token_secret: { type: :secret },
      webhook_secret: { type: :secret },
      settings: { type: :hash, default: {} },
      last_event_at: :datetime
    )
    REPO_CONFIG = JsonbFields::Schema.new(
      branch_filters: { type: :array, of: :string, max_items: 100 },
      job_params: :hash,
      settings: { type: :hash, default: {} }
    )
    PAYLOAD = JsonbFields::Schema.new({}, allow_unknown: true)
  end
end
