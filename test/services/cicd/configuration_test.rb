# frozen_string_literal: true

# Stub classes stand in for the application, so this file only runs without it:
# bin/test starts it in a process of its own (IntegrationPlan's standalone stage)
return if defined?(Rails::TestUnit) || (defined?(Rails.application) && Rails.application)

require_relative '../../test_helpers/cicd_ui_helper'

class CicdConfigurationTest < CicdUiTestCase
  def test_personal_and_cross_team_bindings_are_rejected
    personal = Repo.create!(name: 'Personal', team_id: 0, namespace: Namespace.create!(kind: 'user', entity_id: 1))
    refute @integration.integration_repos.new(repo: personal, binding_key: 'personal').valid?
    personal.update!(team_id: @team.id)
    refute Cicd::RepositoryAccess.team_owned?(personal)
    other_team = Team.create!(name: 'Other')
    other = Repo.create!(name: 'Other', team_id: other_team.id,
      namespace: Namespace.create!(kind: 'team', entity_id: other_team.id))
    refute @integration.integration_repos.new(repo: other, binding_key: 'other').valid?
  end

  def test_new_global_or_repo_integrations_are_not_supported
    %w[global repo].each do |scope|
      integration = Cicd::Integration.new(provider: 'jenkins', name: 'Invalid', scope_type: scope,
        scope_id: (scope == 'repo' ? @repo.id : nil))
      refute integration.valid?
    end
  end

  def test_failed_terminal_run_does_not_permanently_prevent_disabling
    build_run(status: 'completed', conclusion: 'failure', completed_at: Time.current).save!
    assert Cicd::Configuration.save_integration(@integration, enabled: false)
  end

  def test_legacy_global_record_never_enables_a_repository
    @binding.update!(enabled: false)
    legacy = Cicd::Integration.create!(provider: 'jenkins', name: 'Legacy', scope_type: 'team', scope_id: @team.id)
    Cicd::Integration.where(id: legacy.id).update_all(scope_type: 'global', scope_id: nil)
    legacy.reload
    refute legacy.scoped_to_repo?(@repo)
    refute Cicd::RepositoryAccess.enabled?(@repo)
  end

  def test_capability_requires_both_flags_and_an_explicit_binding
    assert Cicd::RepositoryAccess.enabled?(@repo)
    @binding.update!(enabled: false)
    refute Cicd::RepositoryAccess.enabled?(@repo)
    @binding.update!(enabled: true)
    @integration.update!(enabled: false)
    refute Cicd::RepositoryAccess.enabled?(@repo)
    unassigned = Repo.create!(name: 'Unassigned', namespace: @namespace, team_id: @team.id)
    refute Cicd::RepositoryAccess.enabled?(unassigned)
  end

  def test_disabling_one_of_several_bindings_preserves_capability
    create_job('deploy')
    @binding.update!(enabled: false)
    assert Cicd::RepositoryAccess.enabled?(@repo)
  end

  def test_runs_always_come_from_an_integration
    run = build_run(integration: nil, integration_repo: nil, source_key: 'reporter:1')
    refute run.valid?
    assert run.errors.key?(:source_key)
    @binding.update!(enabled: false)
    refute build_run.valid?
    assert_includes build_run.tap(&:valid?).errors[:base], I18n.t('cicd.errors.unconfigured')
  end

  def test_disabled_binding_cannot_use_another_jobs_enabled_configuration
    create_job('other')
    @binding.update!(enabled: false)
    refute build_run.valid?
  end

  def test_transfer_disables_bindings_and_moving_back_does_not_reenable_them
    original = @repo.namespace
    @repo.update!(team_id: 0, namespace: Namespace.create!(kind: 'user', entity_id: 1))
    refute @binding.reload.enabled?
    @repo.update!(team_id: @team.id, namespace: original)
    refute Cicd::RepositoryAccess.enabled?(@repo)
  end

  def test_running_work_blocks_transfer_and_configuration_disable
    run = build_run
    run.save!
    refute @repo.update(team_id: 0, namespace: Namespace.create!(kind: 'user', entity_id: 1))
    @repo.reload
    refute Cicd::Configuration.save_integration(@integration, enabled: false)
    assert @integration.reload.enabled?
    refute Cicd::Configuration.save_binding(@binding, enabled: false)
    assert @binding.reload.enabled?
    run.update!(status: 'completed', conclusion: 'success', completed_at: Time.current)
    @integration.reload
    assert Cicd::Configuration.save_integration(@integration, enabled: false)
    refute @integration.reload.enabled?
    assert Checks::Run.exists?(run.id)
  end

  def test_duplicate_job_assignment_fails_without_losing_existing_bindings
    duplicate = @integration.integration_repos.new(repo: @repo, binding_key: 'tests')
    refute Cicd::Configuration.save_binding(duplicate, enabled: true)
    assert @binding.reload.enabled?
    assert_equal 1, @integration.integration_repos.count
  end

  def test_secret_is_encrypted_and_mask_survives_an_unrelated_update
    assert Cicd::Configuration.save_integration(@integration, signing_secret: 'test-fixture-secret')
    ciphertext = @integration.reload.config.fetch('signing_secret')
    refute_equal 'test-fixture-secret', ciphertext
    assert_equal '[FILTERED]', @integration.signing_secret
    assert_equal 'test-fixture-secret', @integration.secret_value(:config, :signing_secret)
    assert Cicd::Configuration.save_integration(@integration, name: 'Renamed')
    assert_equal ciphertext, @integration.reload.config.fetch('signing_secret')
    refute_includes @integration.serializable_hash.fetch('config').keys, 'signing_secret'
  end

  # PrepareCicdV8Runs renames the v7 key in SQL; the ciphertext is not bound to it
  def test_a_secret_moved_to_another_key_still_decrypts
    @integration.update!(signing_secret: 'moved-secret')
    ciphertext = @integration.reload.config.fetch('signing_secret')
    Cicd::Integration.where(id: @integration.id).update_all(config: { 'auth_token_secret' => ciphertext })
    assert_equal 'moved-secret', @integration.reload.secret_value(:config, :auth_token_secret)
  end

  def test_providers_and_trigger_url
    refute Cicd::Integration.new(provider: 'gitlab', name: 'X', scope_type: 'team', scope_id: @team.id).valid?
    assert Cicd::Integration.new(provider: 'webhook', name: 'X', scope_type: 'team', scope_id: @team.id).valid?
    @integration.update!(base_url: 'http://jenkins:8080/')
    assert_equal 'http://jenkins:8080/job/tests', @integration.trigger_url(@binding)
    @binding.trigger_path = nil
    assert_equal 'http://jenkins:8080', @integration.trigger_url(@binding)
  end

  def test_job_names_checks_and_trigger_paths_are_validated
    assert_equal 'tests/unit', @binding.full_check_name('unit')
    assert_equal 'Unit tests', @binding.check_label('unit')
    assert_equal 'other', @binding.check_label('other')
    [ 'CI', 'ci/lint', '-ci', 'a' * 65 ].each do |name|
      refute @integration.integration_repos.new(repo: @repo, binding_key: name, trigger_path: '/x',
                                                config: { 'checks' => [ { 'key' => 'unit' } ] }).valid?, name
    end
    [ 'job/x', '//host/x', 'http://host/x', '/with space' ].each do |path|
      @binding.trigger_path = path
      refute @binding.valid?, path
    end
    @binding.trigger_path = '/generic-webhook-trigger/invoke?token=gitskiff-ci'
    assert @binding.valid?
    @binding.checks = []
    refute @binding.valid?
    @binding.checks = [ { 'key' => 'unit' }, { 'key' => 'unit' } ]
    refute @binding.valid?
    @binding.checks = [ { 'key' => 'unit' } ]
    @binding.events = []
    refute @binding.valid?
    assert_includes @binding.errors[:base], I18n.t('cicd.errors.events')
  end

  # A job without checks (a v7 job) can still be disabled, keeping its history
  def test_a_disabled_job_is_exempt_from_the_enabled_job_rules
    @binding.update_columns(config: {})
    refute @binding.reload.valid?
    assert Cicd::Configuration.save_binding(@binding, enabled: false)
    refute @binding.reload.enabled?
  end

  def test_enabled_job_names_are_unique_per_repository_across_integrations
    other = Cicd::Integration.create!(provider: 'jenkins', name: 'Other', scope_type: 'team', scope_id: @team.id)
    duplicate = other.integration_repos.new(repo: @repo, binding_key: 'tests', trigger_path: '/x',
                                            config: { 'checks' => [ { 'key' => 'unit' } ] })
    refute duplicate.valid?
    assert_includes duplicate.errors[:base], I18n.t('cicd.errors.job_name_taken')
    duplicate.enabled = false
    assert duplicate.valid?
    @binding.update!(enabled: false)
    duplicate.enabled = true
    assert duplicate.save
  end

  def test_callback_token_is_derived_again_and_revoked_with_its_digest
    run = build_run(kind: 'pipeline', check_key: 'tests')
    run.assign_callback_token
    run.save!
    token = run.callback_token
    assert token.start_with?('gsr_')
    assert_match(/\A[0-9a-f]{64}\z/, run.callback_token_digest)
    refute_includes run.callback_token_digest, token
    reloaded = Checks::Run.find(run.id)
    assert_equal token, reloaded.callback_token
    assert reloaded.callback_token_matches?(token)
    refute reloaded.callback_token_matches?(token.succ)
    refute reloaded.callback_token_matches?(nil)
    reloaded.revoke_callback_token
    reloaded.save!
    assert_nil reloaded.reload.callback_token
    refute reloaded.callback_token_matches?(token)
  end

  def test_only_main_runs_hold_a_callback_token
    run = build_run
    run.assign_callback_token
    refute run.valid?
    assert run.errors.key?(:callback_token_digest)
    refute build_run(kind: 'status').valid?
  end

  def test_latest_attempt_is_ordered_by_execution_instead_of_callback_arrival
    older = build_run(execution_created_at: 2.hours.ago)
    older.save!
    newer = build_run(execution_created_at: 1.hour.ago)
    newer.save!
    older.update!(name: 'Late callback')
    assert_equal newer.id, @repo.check_runs.latest_first.first.id
  end

  def test_only_plain_http_links_without_embedded_credentials_are_renderable
    assert_equal 'http://jenkins:8080/job/demo/1/', Cicd::HttpUrl.safe('http://jenkins:8080/job/demo/1/')
    [ 'javascript:alert(1)', 'https://user:secret@example.com/', '//example.com',
      'https://example.com/?token=secret', "https://example.com/\n", 'https://example.com/#token' ].each do |url|
      assert_nil Cicd::HttpUrl.safe(url)
    end
    assert_equal 'https://ci.example/job/18/console?selected-node=27#x', Cicd::HttpUrl.link('https://ci.example/job/18/console?selected-node=27#x')
    [ 'javascript:alert(1)', 'https://user:secret@example.com/', '//example.com', "https://example.com/\n" ].each do |url|
      assert_nil Cicd::HttpUrl.link(url)
    end
  end

  def test_permission_bit_is_reserved_without_changing_existing_offsets
    rules = TeamRoleRule::RULES[:admin_function][:resources][:team_setting][:rules]
    assert_equal 1 << 8, rules[:cicd][:value]
    assert_equal 1 << 7, rules[:webhook][:value]
    assert_equal [ :permissions_2, 41 ], TeamRoleRule.column_and_offset_for(:team_setting)
    p1, p2 = TeamRole.permissions_from_actions('admin' => { 'team_setting' => [ 'cicd' ] })
    assert_equal 0, p1
    assert_equal (1 << 49) | (1 << 40), p2
    TeamRole.builtin_roles.select { |role| %w[maintainer developer member contractor].include?(role[:ident]) }.each do |role|
      assert_equal 0, role[:permissions_2] & (1 << 49)
    end
  end

  # The roles table of the cases below, gone with the fixture transaction
  def create_team_roles_table
    ActiveRecord::Base.connection.execute(<<~SQL)
      CREATE TEMPORARY TABLE team_roles (
        id bigserial PRIMARY KEY, team_id bigint, ident text, name text, description text,
        permissions_1 bigint, permissions_2 bigint, repo_access_level integer, system_default boolean,
        created_at timestamp, updated_at timestamp
      ) ON COMMIT DROP;
      CREATE UNIQUE INDEX ON team_roles (ident) WHERE team_id IS NULL;
    SQL
    TeamRole.reset_column_information
  end

  def test_builtin_role_seed_grants_cicd_to_admins_and_preserves_custom_roles_on_repeat
    connection = ActiveRecord::Base.connection
    create_team_roles_table
    connection.execute(<<~SQL)
      INSERT INTO team_roles (team_id, ident, permissions_1, permissions_2, system_default)
      VALUES (NULL, 'manager', 0, 1, TRUE), (#{@team.id}, 'manager', 17, 23, FALSE);
    SQL
    seed_path = File.expand_path('../../../db/seeds/003_team_roles.rb', __dir__)

    2.times do
      capture_io { Module.new.module_eval(File.read(seed_path), seed_path) }
      roles = connection.select_all('SELECT ident, permissions_2, repo_access_level FROM team_roles WHERE team_id IS NULL').to_a
      assert_equal 6, roles.size
      roles.each do |role|
        expected = %w[owner manager].include?(role['ident']) ? 1 << 49 : 0
        assert_equal expected, role['permissions_2'] & (1 << 49), role['ident']
        assert_equal 0, role['permissions_2'] & 0xFFFFFFFF, "#{role['ident']}: repository bits retired"
      end
      levels = roles.to_h { |role| [ role['ident'], role['repo_access_level'] ] }
      assert_equal({ 'owner' => 50, 'manager' => 40, 'maintainer' => 30, 'developer' => 20, 'member' => 10, 'contractor' => 0 }, levels)
      custom = connection.select_one("SELECT permissions_1, permissions_2, system_default FROM team_roles WHERE team_id = #{@team.id}")
      assert_equal({ 'permissions_1' => 17, 'permissions_2' => 23, 'system_default' => false }, custom)
    end
  end

  # The seed literals are a second copy of TeamBuiltinRoles#builtin_roles
  # (the seed must not depend on the rule computation): keep them identical
  def test_builtin_role_seed_literals_match_the_computed_roles
    create_team_roles_table
    seed_path = File.expand_path('../../../db/seeds/003_team_roles.rb', __dir__)
    seed_module = Module.new
    capture_io { seed_module.module_eval(File.read(seed_path), seed_path) }
    seed_roles = seed_module.const_get(:BUILTIN_ROLES)
    computed = TeamRole.builtin_roles.index_by { |role| role[:ident] }

    assert_equal computed.keys.sort, seed_roles.map { |role| role[:ident] }.sort
    seed_roles.each do |role|
      assert_equal role.values_at(:name, :description, :permissions_1, :permissions_2, :repo_access_level),
                   computed.fetch(role[:ident]).values_at(:name, :description, :permissions_1, :permissions_2, :repo_access_level),
                   role[:ident]
    end
  end

  def test_repository_level_is_stored_as_one_level_and_validated
    assert_equal [ 0, 10, 20, 30, 40, 50 ], TeamRole::REPO_LEVELS

    create_team_roles_table
    role = TeamRole.new(name: 'level', permissions_1: 0, permissions_2: 0, repo_access_level: 25)
    refute role.valid?
    assert role.errors[:repo_access_level].any?

    # The repository level is not a bit resource: posted repo actions are ignored
    p1, p2 = TeamRole.permissions_from_actions('general' => { 'repo' => %w[read push setting] })
    assert_equal [ 0, 0 ], [ p1, p2 ]
    assert_nil TeamRoleRule::RULES[:general_function][:resources][:repo]
    assert_equal({ col: :permissions_2, offset: 0, retired: true }, TeamRoleRule::RESOURCE_OFFSETS[:repo])
  end
end
