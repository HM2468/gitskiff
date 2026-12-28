# frozen_string_literal: true

# This suite intentionally needs neither Rails boot nor a migrated database.
# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require 'active_support/all'
require 'active_record'

# A booted Rails suite (test/integration_plan.rb) already has the application
# classes and their real configuration
unless defined?(Rails.application) && Rails.application
  # Cicd::Schema validates names with Gitskiff::Regex, which loads standalone
  require_relative '../../lib/gitskiff/regex'
  %w[
    concerns/jsonb_fields concerns/jsonb_fields/schema concerns/cicd_record_validations
    concerns/check_lifecycle cicd checks cicd/schema checks/schema pull_requests/gate_rules
    cicd/integration cicd/integration_repo cicd/integration_event checks/run
  ].each { |path| require_relative "../../app/models/#{path}" }
  require_relative '../../app/services/cicd/allowed_hosts'

  # Stands in for the key Rails derives from secret_key_base
  Checks::Run.callback_token_key = 'test-only-callback-token-key-0000'
end
