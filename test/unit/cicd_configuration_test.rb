# frozen_string_literal: true

return if defined?(Rails.application) && Rails.application

require_relative 'cicd_ui_helper'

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

  def test_system_repositories_are_not_eligible_for_bindings
    @repo.update_columns(type: 'KnowledgeBase')
    refute Cicd::RepositoryAccess.team_owned?(@repo)
    refute Cicd::RepositoryAccess.enabled?(@repo)
  end

  def test_failed_terminal_report_does_not_permanently_prevent_disabling
    build_run(status: 'completed', conclusion: 'failure', completed_at: Time.current, reports_state: 'failed').save!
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
    @integration.integration_repos.create!(repo: @repo, binding_key: 'deploy', external_project_id: 'folder/deploy')
    @binding.update!(enabled: false)
    assert Cicd::RepositoryAccess.enabled?(@repo)
  end

  def test_generic_reporter_cannot_create_runs_for_unconfigured_repository
    @binding.update!(enabled: false)
    run = build_run(integration: nil, integration_repo: nil, source_key: 'reporter:1')
    refute run.valid?
    assert_includes run.errors[:base], I18n.t('cicd.errors.unconfigured')
  end

  def test_disabled_binding_cannot_use_another_jobs_enabled_configuration
    @integration.integration_repos.create!(repo: @repo, binding_key: 'other', external_project_id: 'folder/other')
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
    refute Cicd::Configuration.save_integration(@integration, enabled: false)
    run.update!(reports_state: 'ready')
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
    assert Cicd::Configuration.save_integration(@integration, api_token_secret: 'test-fixture-token')
    ciphertext = @integration.reload.config.fetch('api_token_secret')
    refute_equal 'test-fixture-token', ciphertext
    assert_equal '[FILTERED]', @integration.api_token_secret
    assert Cicd::Configuration.save_integration(@integration, name: 'Renamed')
    assert_equal ciphertext, @integration.reload.config.fetch('api_token_secret')
    refute_includes @integration.serializable_hash.fetch('config').keys, 'api_token_secret'
  end

  def test_latest_attempt_is_ordered_by_execution_instead_of_callback_arrival
    older = build_run(execution_created_at: 2.hours.ago)
    older.save!
    newer = build_run(execution_created_at: 1.hour.ago)
    newer.save!
    older.update!(provider_updated_at: Time.current)
    assert_equal newer.id, @repo.check_runs.latest_first.first.id
  end

  def test_only_plain_http_links_without_embedded_credentials_are_renderable
    assert_equal 'http://jenkins:8080/job/demo/1/', Cicd::HttpUrl.safe('http://jenkins:8080/job/demo/1/')
    [ 'javascript:alert(1)', 'https://user:secret@example.com/', '//example.com',
      'https://example.com/?token=secret', "https://example.com/\n", 'https://example.com/#token' ].each do |url|
      assert_nil Cicd::HttpUrl.safe(url)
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
    TeamRole.builtin_roles.select { |role| %w[developer member contractor].include?(role[:ident]) }.each do |role|
      assert_equal 0, role[:permissions_2] & (1 << 49)
    end
  end

  def test_builtin_role_seed_grants_cicd_to_admins_and_preserves_custom_roles_on_repeat
    connection = ActiveRecord::Base.connection
    connection.execute(<<~SQL)
      CREATE TEMPORARY TABLE team_roles (
        id bigserial PRIMARY KEY, team_id bigint, ident text, name text, description text,
        permissions_1 bigint, permissions_2 bigint, system_default boolean,
        created_at timestamp, updated_at timestamp
      ) ON COMMIT DROP;
      CREATE UNIQUE INDEX ON team_roles (ident) WHERE team_id IS NULL;
      INSERT INTO team_roles (team_id, ident, permissions_1, permissions_2, system_default)
      VALUES (NULL, 'manager', 0, 1, TRUE), (#{@team.id}, 'manager', 17, 23, FALSE);
    SQL
    seed_path = File.expand_path('../../db/seeds/003_team_roles.rb', __dir__)

    2.times do
      capture_io { Module.new.module_eval(File.read(seed_path), seed_path) }
      roles = connection.select_all('SELECT ident, permissions_2 FROM team_roles WHERE team_id IS NULL').to_a
      assert_equal 5, roles.size
      roles.each do |role|
        expected = %w[owner manager].include?(role['ident']) ? 1 << 49 : 0
        assert_equal expected, role['permissions_2'] & (1 << 49), role['ident']
      end
      custom = connection.select_one("SELECT permissions_1, permissions_2, system_default FROM team_roles WHERE team_id = #{@team.id}")
      assert_equal({ 'permissions_1' => 17, 'permissions_2' => 23, 'system_default' => false }, custom)
    end
  end
end
