# frozen_string_literal: true

module Checks
  module Schema
    DISPATCH = JsonbFields::Schema.new(
      status: :integer, error: { type: :string, max: 1024 }, at: :datetime
    )
    # requested_checks, dispatch, dispatched_at and token_salt are set on main
    # runs only; token_salt derives the callback token (Checks::Run#callback_token)
    RUN_DETAIL = JsonbFields::Schema.new(
      details_url: { type: :string, max: 2048 }, summary: { type: :string, max: 65_535 },
      trigger_event: { type: :string, in: %w[pull_request push rerun] },
      requested_checks: { type: :array, of: :string, max_items: Cicd::Schema::MAX_CHECKS },
      dispatch: { type: :hash, schema: DISPATCH },
      dispatched_at: :datetime, started_at: :datetime, last_callback_at: :datetime,
      token_salt: { type: :string, max: 64 }
    )
  end
end
