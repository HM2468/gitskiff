# frozen_string_literal: true

module PullRequests
  # branch_protection_policies.status_check_rules (docs/design/cicd_design.md 5.6):
  #   { "version": 2, "required_checks": ["ci/lint", "ci/test"] }
  # Full check names ("<job>/<check>"), enforced by PullRequests::CheckGate
  # while require_status_checks is on.
  class GateRules < JsonbFields::Schema
    MAX_CHECKS = 100

    def initialize
      super(
        version: { type: :integer, in: [ 2 ], default: 2 },
        required_checks: { type: :array, of: :string, max_items: MAX_CHECKS, default: [] }
      )
    end

    def normalize(input, path: '')
      result = super
      return result if result.errors.any?

      names = Array(result.value['required_checks'])
      errors = names.each_with_index.filter_map do |name, index|
        [ "required_checks[#{index}]", :invalid, {} ] unless Gitskiff::Regex::CICD_CHECK_NAME.match?(name)
      end
      errors << [ 'required_checks', :taken, {} ] if names.uniq.size != names.size
      Result.new(value: result.value, errors:)
    end

    SCHEMA = new
  end
end
