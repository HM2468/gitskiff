# frozen_string_literal: true

module Checks
  module Schema
    LOCATION = JsonbFields::Schema.new(
      start_line: { type: :integer, min: 1 }, end_line: { type: :integer, min: 1 },
      start_column: { type: :integer, min: 1 }, end_column: { type: :integer, min: 1 }
    )
    RUN_DETAIL = JsonbFields::Schema.new(
      external_url: { type: :string, max: 2048 }, run_number: { type: :integer, min: 0 },
      trigger_event: { type: :string, in: %w[push pull_request tag schedule manual api rerun] },
      title: { type: :string, max: 1024 }, summary: { type: :string, max: 65_535 },
      actions: { type: :array, of: :string, values: %w[rerun cancel approve], default: [] },
      expected_reports: { type: :array, of: :string, max_items: 100, default: [] },
      queued_at: :datetime, started_at: :datetime, tested_sha: { type: :string, max: 64 }
    )
    STEP_DETAIL = JsonbFields::Schema.new(
      kind: { type: :string, required: true, in: %w[stage workflow job step task] },
      name: { type: :string, required: true, max: 255 }, allow_failure: :boolean,
      runner_name: { type: :string, max: 255 }, log_url: { type: :string, max: 2048 },
      external_url: { type: :string, max: 2048 }, started_at: :datetime, completed_at: :datetime
    )
    REPORT_DETAIL = JsonbFields::Schema.new(
      object_key: { type: :string, max: 2048 }, file_name: { type: :string, max: 1024 },
      parser_version: { type: :string, max: 128 }, stats: :hash,
      error: { type: :string, max: 8192 }, error_code: { type: :string, max: 128 },
      retention_days: { type: :integer, min: 1 }
    )
    FINDING_DETAIL = JsonbFields::Schema.new(
      location: { type: :hash, schema: LOCATION },
      category: { type: :string, in: %w[bug vulnerability code_smell style performance test review] },
      tool: { type: :string, max: 255 }, rule_id: { type: :string, max: 255 },
      title: { type: :string, max: 1024 }, message: { type: :string, max: 65_535 },
      suggestion: { type: :string, max: 65_535 }, external_id: { type: :string, max: 512 },
      external_url: { type: :string, max: 2048 }
    )
    TEST_DETAIL = JsonbFields::Schema.new(
      suite: { type: :string, max: 1024 }, classname: { type: :string, max: 1024 },
      name: { type: :string, required: true, max: 1024 }, duration_ms: { type: :number, min: 0 },
      file: { type: :string, max: 1024 }, line: { type: :integer, min: 1 },
      failure_message: { type: :string, max: 8192 }, failure_detail: { type: :string, max: 65_535 }
    )
    METRIC_DETAIL = JsonbFields::Schema.new(
      unit: { type: :string, max: 64 }, comparator: { type: :string, in: %w[gt gte lt lte eq neq] },
      threshold: :number, result: { type: :string, in: %w[passed failed unknown] },
      base_value: :number, baseline_sha: { type: :string, max: 64 }
    )
    ARTIFACT_DETAIL = JsonbFields::Schema.new(
      name: { type: :string, required: true, max: 1024 },
      kind: { type: :string, in: %w[archive report log coverage sbom sarif junit image] },
      external_url: { type: :string, max: 2048 }, object_key: { type: :string, max: 2048 },
      size: { type: :integer, min: 0 }, content_type: { type: :string, max: 255 },
      checksum: { type: :string, max: 255 }
    )
    DISMISSAL_DETAIL = JsonbFields::Schema.new(
      reason: { type: :string, required: true, in: %w[false_positive wont_fix accepted_risk] },
      comment: { type: :string, max: 8192 }, revocation_reason: { type: :string, max: 8192 }
    )
  end
end
