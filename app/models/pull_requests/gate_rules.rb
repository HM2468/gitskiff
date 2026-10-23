# frozen_string_literal: true

module PullRequests
  class GateRules < JsonbFields::Schema
    SOURCE = { type: :string, required: true, max: 128, pattern: CicdRecordValidations::SOURCE_PATTERN }.freeze
    CHECK_KEY = { type: :string, required: true, max: 255, pattern: /\S/ }.freeze
    SELECTOR = JsonbFields::Schema.new(source_key: SOURCE, check_key: CHECK_KEY)
    SEVERITIES = JsonbFields::Schema.new(%i[info low medium high critical].to_h { |key| [ key, { type: :integer, min: 0 } ] })
    FINDING_RULE = JsonbFields::Schema.new(
      source_key: SOURCE, check_key: CHECK_KEY, tool_key: { type: :string, required: true, max: 128 },
      max_introduced: { type: :hash, required: true, schema: SEVERITIES },
      unknown_severity: { type: :string, in: %w[block allow], default: 'block' }
    )
    METRIC_RULE = JsonbFields::Schema.new(
      source_key: SOURCE, check_key: CHECK_KEY, key: { type: :string, required: true, max: 128 },
      comparator: { type: :string, required: true, in: %w[gt gte lt lte eq neq] },
      threshold: { type: :number, required: true },
      missing: { type: :string, in: %w[block allow], default: 'block' }
    )
    WINDOW = JsonbFields::Schema.new(
      sprint_id: { type: :integer, min: 1 },
      from: { type: :datetime, required: true, offset: true },
      to: { type: :datetime, required: true, offset: true }
    )

    def initialize
      super(
        version: { type: :integer, in: [ 1 ] }, required_checks: { type: :array, of: SELECTOR, max_items: 100 },
        warning_blocks: :boolean, missing_baseline: { type: :string, in: %w[block allow] },
        findings: { type: :array, of: FINDING_RULE, max_items: 100 },
        metrics: { type: :array, of: METRIC_RULE, max_items: 100 },
        require_linked_ticket: :boolean, linked_ticket_states: { type: :array, of: :integer, max_items: 100 },
        freeze_windows: { type: :array, of: WINDOW, max_items: 100 }
      )
    end

    def normalize(input, path: '')
      result = super
      return result if result.errors.any?

      errors = []
      Array(result.value['freeze_windows']).each_with_index do |window, index|
        if Time.iso8601(window['to']) <= Time.iso8601(window['from'])
          errors << [ "freeze_windows[#{index}].to", :invalid, {} ]
        end
      end
      if Array(result.value['linked_ticket_states']).any? { |id| id <= 0 }
        errors << [ 'linked_ticket_states', :invalid, {} ]
      end
      Result.new(value: result.value, errors:)
    end

    SCHEMA = new
    OVERRIDE_DETAIL = JsonbFields::Schema.new(
      reason: { type: :string, required: true, max: 8192 }, comment: { type: :string, max: 8192 },
      check_selector: { type: :hash, schema: SELECTOR }, gate_snapshot: { type: :hash, required: true },
      base_sha: { type: :string, max: 64 }, run_ids: { type: :array, of: :integer },
      report_ids: { type: :array, of: :integer }, policy_version: :integer,
      policy_digest: { type: :string, max: 64 }, revocation_reason: { type: :string, max: 8192 }
    )
  end
end
