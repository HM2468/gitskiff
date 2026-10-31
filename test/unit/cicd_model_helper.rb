# frozen_string_literal: true

# This suite intentionally needs neither Rails boot nor a migrated database.
require 'minitest/autorun'
require 'active_support/all'
require 'active_record'

%w[
  concerns/jsonb_fields concerns/jsonb_fields/schema concerns/cicd_record_validations
  concerns/check_lifecycle cicd checks cicd/schema checks/schema pull_requests/gate_rules
  cicd/integration cicd/integration_repo cicd/integration_event checks/run
].each { |path| require_relative "../../app/models/#{path}" }
