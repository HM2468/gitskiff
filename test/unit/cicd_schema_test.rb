# frozen_string_literal: true

require_relative 'cicd_model_helper'

class CicdSchemaTest < Minitest::Test
  def test_schema_casts_fields_and_keeps_independent_default_arrays
    schema = Checks::Schema::RUN_DETAIL
    first = schema.normalize({ 'run_number' => '12', 'started_at' => Time.utc(2026, 10, 23) })
    assert_empty first.errors
    assert_equal 12, first.value['run_number']
    assert_equal '2026-10-23T00:00:00.000000Z', first.value['started_at']
    first.value['expected_reports'] << 'junit/backend'
    assert_empty schema.normalize({}).value['expected_reports']
  end

  def test_unknown_nested_system_fields_are_rejected_with_their_path
    result = Checks::Schema::FINDING_DETAIL.normalize({ 'location' => { 'start_line' => 1, 'typo' => 2 } })
    assert_includes result.errors.map(&:first), 'location.typo'
    result = Checks::Schema::RUN_DETAIL.normalize({ 'attempt' => 10 })
    assert_includes result.errors.map(&:first), 'attempt'
  end

  def test_empty_or_malformed_required_display_fields_are_rejected
    [ {}, { 'name' => '  ' }, { 'name' => [ 'not text' ] } ].each do |input|
      refute_empty Checks::Schema::TEST_DETAIL.normalize(input).errors
    end
  end

  def test_invalid_enums_and_array_elements_do_not_silently_cast
    refute_empty Checks::Schema::RUN_DETAIL.normalize({ 'actions' => [ 'delete' ] }).errors
    refute_empty Checks::Schema::RUN_DETAIL.normalize({ 'expected_reports' => [ 42 ] }).errors
    refute_empty Checks::Schema::STEP_DETAIL.normalize({ 'kind' => 'unknown', 'name' => 'Build' }).errors
  end

  def test_jsonb_rejects_non_objects_non_finite_numbers_and_excessive_nesting
    schema = Cicd::Schema::PAYLOAD
    [ [], 'not an object', { 'value' => Float::NAN }, { 'value' => Float::INFINITY }, { 'value' => BigDecimal('NaN') } ].each do |input|
      refute_empty schema.normalize(input).errors
    end
    nested = 20.times.reduce({}) { |value, _index| { 'child' => value } }
    refute_empty schema.normalize(nested).errors
    refute_empty schema.normalize({ 'data' => 'x' * (JsonbFields::Schema::MAX_BYTES + 1) }).errors
  end

  def test_platform_settings_allow_extensions_without_opening_system_fields
    assert_empty Cicd::Schema::CONFIG.normalize({ 'settings' => { 'jenkins_plugin' => { 'version' => 2 } } }).errors
    refute_empty Cicd::Schema::CONFIG.normalize({ 'unknown_system_key' => 1 }).errors
  end

  def test_nested_sensitive_values_are_redacted_without_destroying_status_data
    payload = { 'headers' => { 'Authorization' => 'Bearer example', 'Cookie' => 'session=example' },
                'jobs' => [ { 'api_token' => 'example', 'accessToken' => 'example', 'status' => 'success' } ], 'delivery_id' => 'event-1' }
    scrubbed = JsonbFields.redact_payload(payload)
    assert_equal '[FILTERED]', scrubbed.dig('headers', 'Authorization')
    assert_equal '[FILTERED]', scrubbed.dig('jobs', 0, 'api_token')
    assert_equal '[FILTERED]', scrubbed.dig('jobs', 0, 'accessToken')
    assert_equal 'success', scrubbed.dig('jobs', 0, 'status')
    assert_equal 'event-1', scrubbed['delivery_id']
    assert_equal 'Bearer example', payload.dig('headers', 'Authorization')
  end

  def test_rules_require_stable_sources_and_reject_missing_metric_thresholds
    schema = PullRequests::GateRules::SCHEMA
    result = schema.normalize({ 'required_checks' => [ { 'source_key' => 'cicd_integration:42', 'check_key' => 'backend/tests' } ],
                                'metrics' => [ { 'source_key' => 'reporter:9', 'check_key' => 'coverage',
                                                'key' => 'coverage', 'comparator' => 'gte', 'threshold' => 80 } ] })
    assert_empty result.errors
    assert_equal 'block', result.value['metrics'].first['missing']
    refute_empty schema.normalize({ 'required_checks' => [ { 'check_key' => 'build' } ] }).errors
    refute_empty schema.normalize({ 'required_checks' => [ { 'source_key' => 'any', 'check_key' => '*' } ] }).errors
    refute_empty schema.normalize({ 'metrics' => [ { 'key' => 'coverage' } ] }).errors
  end

  def test_freeze_windows_require_explicit_offsets_and_an_increasing_interval
    schema = PullRequests::GateRules::SCHEMA
    valid = { 'from' => '2026-11-01T00:00:00+08:00', 'to' => '2026-11-02T00:00:00+08:00' }
    assert_empty schema.normalize({ 'freeze_windows' => [ valid ] }).errors
    refute_empty schema.normalize({ 'freeze_windows' => [ valid.merge('to' => valid['from']) ] }).errors
    refute_empty schema.normalize({ 'freeze_windows' => [ valid.merge('from' => '2026-11-01T00:00:00') ] }).errors
    refute_empty schema.normalize({ 'freeze_windows' => [ valid.merge('to' => 'invalid') ] }).errors
    refute_empty schema.normalize({ 'freeze_windows' => [ valid.merge('to' => '2027-02-30T00:00:00+08:00') ] }).errors
  end

  def test_domain_models_use_the_documented_table_names_and_foreign_keys
    { Cicd::Integration => 'cicd_integrations', Cicd::IntegrationRepo => 'cicd_integration_repos',
      Cicd::IntegrationEvent => 'cicd_integration_events', Checks::Run => 'check_runs',
      Checks::Finding => 'check_findings', Checks::FindingDismissal => 'check_finding_dismissals',
      PrGateOverride => 'pr_gate_overrides', Deployment => 'deployments' }.each do |model, table|
      assert_equal table, model.table_name
    end
    assert_equal 'Cicd::Integration', Checks::Run.reflect_on_association(:integration).class_name
    assert_equal 'integration_repo_id', Checks::Run.reflect_on_association(:integration_repo).foreign_key
    assert_equal 'Checks::Report', Checks::Finding.reflect_on_association(:report).class_name
    assert_equal 'Checks::Step', Checks::Step.reflect_on_association(:parent).class_name
    assert_equal 'current_deployment_id', DeploymentEnvironment.reflect_on_association(:current_deployment).foreign_key
  end
end
