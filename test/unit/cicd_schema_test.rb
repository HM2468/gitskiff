# frozen_string_literal: true

require_relative 'cicd_model_helper'

class CicdSchemaTest < Minitest::Test
  def test_schema_casts_fields_and_keeps_independent_default_arrays
    first = Checks::Schema::RUN_DETAIL.normalize({ 'dispatch' => { 'status' => '502' }, 'started_at' => Time.utc(2026, 10, 23) })
    assert_empty first.errors
    assert_equal 502, first.value.dig('dispatch', 'status')
    assert_equal '2026-10-23T00:00:00.000000Z', first.value['started_at']

    job = Cicd::Schema::REPO_CONFIG.normalize({})
    assert_empty job.errors
    assert_equal [ 'pull_request' ], job.value['events']
    assert_equal 60, job.value['timeout_minutes']
    job.value['events'] << 'push'
    assert_equal [ 'pull_request' ], Cicd::Schema::REPO_CONFIG.normalize({}).value['events']
  end

  def test_unknown_system_fields_are_rejected_with_their_path
    result = Checks::Schema::RUN_DETAIL.normalize({ 'attempt' => 10 })
    assert_includes result.errors.map(&:first), 'attempt'
  end

  def test_invalid_enums_and_array_elements_do_not_silently_cast
    refute_empty Checks::Schema::RUN_DETAIL.normalize({ 'trigger_event' => 'tag' }).errors
    refute_empty Checks::Schema::RUN_DETAIL.normalize({ 'requested_checks' => [ 42 ] }).errors
    job = Cicd::Schema::REPO_CONFIG
    refute_empty job.normalize({ 'events' => [ 'tag' ] }).errors
    refute_empty job.normalize({ 'events' => [ 42 ] }).errors
    refute_empty job.normalize({ 'checks' => [ { 'key' => 'Bad Key' } ] }).errors
    refute_empty job.normalize({ 'checks' => [ { 'name' => 'No key' } ] }).errors
    refute_empty job.normalize({ 'checks' => Array.new(51) { |index| { 'key' => "c#{index}" } } }).errors
    refute_empty job.normalize({ 'timeout_minutes' => 0 }).errors
    refute_empty job.normalize({ 'timeout_minutes' => 1441 }).errors
    assert_empty job.normalize({ 'checks' => [ { 'key' => 'api-docs', 'name' => 'API docs' }, { 'key' => 'go_test.v2' } ] }).errors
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

  def test_integration_config_declares_only_the_v8_connection_fields
    assert_empty Cicd::Schema::CONFIG.normalize({ 'base_url' => 'http://jenkins:8080', 'signing_secret' => 's',
                                                  'auth_token_secret' => 't' }).errors
    %w[webhook_secret api_token_secret settings credentials_ref].each do |legacy|
      refute_empty Cicd::Schema::CONFIG.normalize({ legacy => 'x' }).errors, legacy
    end
    assert_equal %w[signing_secret auth_token_secret], Cicd::Schema::CONFIG.secret_keys
  end

  def test_allowed_hosts_parse_names_and_ranges_and_ignore_the_rest
    hosts = Cicd::AllowedHosts.new("Jenkins.Internal., 10.0.0.0/8\n192.168.1.5 fd00::/8 not_a_host 999.1.1.1/40")
    assert_equal [ 'jenkins.internal' ], hosts.hostnames
    assert_equal 3, hosts.ranges.size
    assert hosts.allowed?('JENKINS.internal')
    assert hosts.allowed?('ci.example', '10.20.30.40')
    assert hosts.allowed?('ci.example', '192.168.1.5')
    assert hosts.allowed?('ci.example', 'fd12::1')
    refute hosts.allowed?('ci.example', '192.168.1.6')
    refute hosts.allowed?('ci.example', 'not an ip')
    refute hosts.allowed?('other.internal')
    refute Cicd::AllowedHosts.new('').allowed?('jenkins.internal', '10.0.0.1')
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
                                'metrics' => [ { 'source_key' => 'cicd_integration:9', 'check_key' => 'coverage',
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
      Cicd::IntegrationEvent => 'cicd_integration_events', Checks::Run => 'check_runs' }.each do |model, table|
      assert_equal table, model.table_name
    end
    assert_equal 'Cicd::Integration', Checks::Run.reflect_on_association(:integration).class_name
    assert_equal 'integration_repo_id', Checks::Run.reflect_on_association(:integration_repo).foreign_key
    assert_equal 'parent_run_id', Checks::Run.reflect_on_association(:child_runs).foreign_key
  end
end
