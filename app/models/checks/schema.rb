# frozen_string_literal: true

module Checks
  module Schema
    DISPATCH = JsonbFields::Schema.new(
      status: :integer, error: { type: :string, max: 1024 }, at: :datetime
    )
    # Why the system, not the CI, ended a run; the result pages (slice S4)
    # render it through locale keys, summary holds only what the CI reported
    REASONS = %w[superseded dispatch_failed dispatch_blocked no_response timed_out not_reported].freeze
    # What started a main run: the event (Cicd::Trigger) or the rerun mode
    TRIGGER_REASONS = %w[created push_code reopened push rerun_all rerun_failed rerun_single].freeze

    # requested_checks, dispatch, dispatched_at and token_salt are set on main
    # runs only; token_salt derives the callback token (Checks::Run#callback_token)
    RUN_DETAIL = JsonbFields::Schema.new(
      details_url: { type: :string, max: 2048 }, summary: { type: :string, max: 65_535 },
      trigger_event: { type: :string, in: %w[pull_request push rerun] },
      trigger_reason: { type: :string, in: TRIGGER_REASONS },
      requested_checks: { type: :array, of: :string, max_items: Cicd::Schema::MAX_CHECKS },
      dispatch: { type: :hash, schema: DISPATCH },
      dispatched_at: :datetime, started_at: :datetime, last_callback_at: :datetime,
      token_salt: { type: :string, max: 64 }, reason: { type: :string, in: REASONS }
    )
  end
end
