# frozen_string_literal: true

module Checks
  module Schema
    RUN_DETAIL = JsonbFields::Schema.new(
      external_url: { type: :string, max: 2048 }, run_number: { type: :integer, min: 0 },
      trigger_event: { type: :string, in: %w[push pull_request tag schedule manual api rerun] },
      title: { type: :string, max: 1024 }, summary: { type: :string, max: 65_535 },
      actions: { type: :array, of: :string, values: %w[rerun cancel approve], default: [] },
      queued_at: :datetime, started_at: :datetime, tested_sha: { type: :string, max: 64 }
    )
  end
end
