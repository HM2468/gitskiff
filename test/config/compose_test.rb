# frozen_string_literal: true

# Standalone: ruby -Itest test/config/compose_test.rb
# Exercises real Compose merging without a daemon, user settings, or migrations.
require 'minitest/autorun'
require 'json'
require 'open3'
require 'fileutils'
require 'tmpdir'
require 'shellwords'

class ComposeConfigurationTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  APPLICATIONS = %w[gateway init-secrets rails gitaly-1 git-gate lfsd mcp].freeze
  JENKINS_STACK = %w[jenkins-init jenkins jenkins-agent docker registry].freeze

  def setup
    FileUtils.mkdir_p(File.join(ROOT, 'tmp'))
    @dir = Dir.mktmpdir('compose-config-', File.join(ROOT, 'tmp'))
    %w[compose.yml compose.dev.yml compose.prod.yml compose.infra.yml compose.ci.yml compose.ci.native.yml].each do |name|
      FileUtils.cp(File.join(ROOT, 'docker', name), @dir)
    end
    FileUtils.cp(File.join(ROOT, 'docker/config.example.yml'), File.join(@dir, 'config.yml'))
    @env = {
      'DATA_DIR' => File.join(@dir, 'data'), 'GITSKIFF_REVISION' => '123abcd',
      'DB_PASSWORD' => 'fixture-database', 'S3_SECRET_KEY' => 'fixture-storage',
      'REDIS_PASSWORD' => '', 'SMTP_PASSWORD' => '', 'COMPOSE_PROFILES' => '',
      'DOCKER_CONFIG' => File.join(@dir, 'docker-config')
    }
    FileUtils.mkdir_p(@env.fetch('DOCKER_CONFIG'))
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def test_dev_starts_the_complete_stack_without_customer_config
    FileUtils.rm(File.join(@dir, 'config.yml'))
    services = config('dev').fetch('services')
    assert_equal (APPLICATIONS + %w[postgres18 redis minio minio-setup mailpit]).sort, services.keys.sort
    %w[gateway rails gitaly-1 git-gate lfsd mcp].each do |name|
      assert_equal "gitskiff/#{name == 'gitaly-1' ? 'gitaly' : name}:dev", services.fetch(name).fetch('image')
    end
    assert_equal 'postgres18', services.dig('rails', 'environment', 'DB_HOST')
    assert_postgres18(services)
    assert_equal 'mailpit', services.dig('rails', 'environment', 'SMTP_ADDRESS')
    assert_equal 'gitskiff.test', services.dig('mcp', 'environment', 'GITSKIFF_HOST')
    assert_equal '2222', services.dig('rails', 'environment', 'GITSKIFF_SSH_PORT')
    assert_equal 'service_completed_successfully', services.dig('rails', 'depends_on', 'minio-setup', 'condition')
    assert_equal 'service_healthy', services.dig('git-gate', 'depends_on', 'gitaly-1', 'condition')
    targets = services.fetch('gateway').fetch('volumes').map { |v| v.fetch('target') }
    assert_includes targets, '/etc/nginx/env/upstreams.conf'
    refute_includes targets, '/etc/nginx/env'
    assert_includes services.dig('gateway', 'networks', 'default', 'aliases'), 'gitskiff.test'
    JENKINS_STACK.each { |name| refute services.key?(name), "#{name} must stay opt-in" }
    services.each_value do |service|
      Array(service['ports']).each { |port| assert_equal '127.0.0.1', port.fetch('host_ip') }
    end
  end

  def test_dev_ci_overlay_adds_the_isolated_jenkins_stack
    FileUtils.rm(File.join(@dir, 'config.yml'))
    project = config('dev', ci: true)
    services = project.fetch('services')
    assert_equal 'gitskiff-dev', project.fetch('name')
    assert_equal (APPLICATIONS + %w[postgres18 redis minio minio-setup mailpit] + JENKINS_STACK).sort, services.keys.sort
    assert_equal 'service_completed_successfully', services.dig('jenkins', 'depends_on', 'jenkins-init', 'condition')
    assert_equal 'tcp://docker:2376', services.dig('jenkins-agent', 'environment', 'DOCKER_HOST')
    assert_includes services.dig('registry', 'networks', 'default', 'aliases'), 'registry.gitskiff.test'
    assert services.fetch('docker').fetch('privileged')
    refute services.fetch('jenkins').key?('extra_hosts'), 'dev resolves gitskiff.test through the gateway alias'
    assert_jenkins_stack_is_contained(services)
  end

  def test_ci_standalone_runs_only_the_jenkins_stack
    project = config_files(%w[compose.ci.yml compose.ci.native.yml])
    services = project.fetch('services')
    assert_equal 'gitskiff-ci', project.fetch('name')
    assert_equal JENKINS_STACK.sort, services.keys.sort
    %w[jenkins jenkins-agent docker].each do |name|
      assert_includes services.fetch(name).fetch('extra_hosts'), 'gitskiff.test=host-gateway'
    end
    assert_jenkins_stack_is_contained(services)
  end

  def test_prod_has_no_infrastructure_even_with_legacy_profiles
    @env['COMPOSE_PROFILES'] = 'postgres,redis,minio,mailpit'
    services = config('prod').fetch('services')
    assert_equal APPLICATIONS.sort, services.keys.sort
    assert_equal 'db.example.com', services.dig('rails', 'environment', 'DB_HOST')
    assert_equal 'Asia/Shanghai', services.dig('rails', 'environment', 'GITSKIFF_CRON_TIME_ZONE')
    assert_equal '0', services.dig('gitaly-1', 'environment', 'GITALY_MAINTENANCE_START_HOUR')
    assert_equal 'Asia/Shanghai', services.dig('gitaly-1', 'environment', 'GITSKIFF_CRON_TIME_ZONE')
    assert_equal 'smtp.example.com', services.dig('rails', 'environment', 'SMTP_ADDRESS')
    assert_equal 'git.example.com', services.dig('mcp', 'environment', 'GITSKIFF_HOST')
    assert_equal '2222', services.dig('rails', 'environment', 'GITSKIFF_SSH_PORT')
    assert_equal 'http://rails:3000', services.dig('mcp', 'environment', 'GITSKIFF_RAILS_URL')
    %w[rails gitaly-1 git-gate lfsd mcp].each do |name|
      refute services.fetch(name).key?('ports'), "#{name} must not publish internal ports"
      assert_equal 'unless-stopped', services.fetch(name).fetch('restart')
    end
  end

  def test_dev_gitaly_backs_up_repositories_into_the_dev_minio
    FileUtils.rm(File.join(@dir, 'config.yml'))
    gitaly = config('dev').fetch('services').fetch('gitaly-1')
    assert_equal 's3://gitskiff-gitaly-backups?endpoint=http://minio:9000&use_path_style=true',
                 gitaly.dig('environment', 'GITALY_BACKUP_URL')
    assert_equal 'minioadmin', gitaly.dig('environment', 'AWS_ACCESS_KEY_ID')
    assert_equal 'fixture-storage', gitaly.dig('environment', 'AWS_SECRET_ACCESS_KEY')
    assert_equal 'service_completed_successfully', gitaly.dig('depends_on', 'minio-setup', 'condition')
  end

  def test_prod_repository_backups_are_off_until_configured
    @env['GITALY_BACKUP_SECRET_KEY'] = 'fixture-backup'
    environment = config('prod').fetch('services').fetch('gitaly-1').fetch('environment')
    assert_equal '', environment.fetch('GITALY_BACKUP_URL')
    assert_equal '', environment.fetch('AWS_ACCESS_KEY_ID')
    assert_equal 'fixture-backup', environment.fetch('AWS_SECRET_ACCESS_KEY')
  end

  def test_gateway_image_carries_the_assets_of_the_same_version
    config = config('prod')
    services = config.fetch('services')
    assert_equal 'gitskiff/gateway:123abcd', services.dig('gateway', 'image')
    assert_equal 'gitskiff/rails:123abcd', services.dig('rails', 'image')
    %w[gateway rails].each do |name|
      targets = Array(services.fetch(name)['volumes']).map { |v| v.fetch('target') }
      refute targets.any? { |target| target.include?('assets') }, "#{name} must not share assets through a volume"
    end
    assert_empty config.fetch('volumes', {}), 'no named volumes: assets live in the gateway image'
  end

  def test_prod_preserves_secrets_and_history_mounts
    services = config('prod').fetch('services')
    assert services.fetch('gitaly-1').key?('healthcheck')
    %w[rails gitaly-1 git-gate lfsd mcp].each do |name|
      mount = services.fetch(name).fetch('volumes').find { |v| v['target'] == '/run/gitskiff/secrets' }
      assert_equal File.join(@dir, 'data/secrets'), mount.fetch('source')
      assert mount.fetch('read_only')
    end
    assert_equal File.join(@dir, 'data/repositories'), services.fetch('gitaly-1').fetch('volumes').first.fetch('source')
  end

  def test_prod_keeps_the_rails_log_files_under_data_dir
    services = config('prod').fetch('services')
    logs = File.join(@dir, 'data/logs')
    mount = services.fetch('rails').fetch('volumes').find { |v| v['target'] == '/home/git/gitskiff/log' }
    assert_equal logs, mount&.fetch('source')
    refute mount['read_only']
    # init-secrets hands the directory to the git user the rails image runs as
    init = services.fetch('init-secrets').fetch('volumes').find { |v| v['source'] == logs }
    assert_equal '/data/logs', init&.fetch('target')
  end

  def test_optional_database_is_explicit_and_not_published
    services = config('prod', infra: true, profiles: [ 'postgres' ]).fetch('services')
    assert services.key?('postgres18')
    assert_postgres18(services)
    refute services.key?('mailpit')
    refute services.key?('redis')
    refute services.key?('minio')
    refute services.fetch('postgres18').key?('ports')
    assert_equal 'service_healthy', services.dig('rails', 'depends_on', 'postgres18', 'condition')
  end

  def test_prod_rejects_missing_database_credentials
    @env['DB_PASSWORD'] = ''
    _output, error, status = render('prod')
    refute status.success?
    assert_includes error, 'DB_PASSWORD'
  end

  def test_dev_wrapper_selects_only_the_isolated_dev_configuration
    docker_dir = File.join(@dir, 'docker')
    bin_dir = File.join(@dir, 'bin')
    FileUtils.mkdir_p([ docker_dir, bin_dir ])
    wrapper = File.join(docker_dir, 'compose.sh')
    FileUtils.cp(File.join(ROOT, 'docker/compose.sh'), wrapper)
    fake_docker = File.join(bin_dir, 'docker')
    File.write(fake_docker, "#!/bin/sh\nprintf '%s\\n' \"$@\"\n")
    FileUtils.chmod(0o755, fake_docker)

    args = wrapper_args(wrapper, bin_dir, 'dev', 'config', '--quiet')
    assert_equal 'compose', args.first
    assert_equal '/dev/null', args[args.index('--env-file') + 1]
    assert_includes args, File.join(docker_dir, 'compose.dev.yml')
    refute_includes args, File.join(docker_dir, 'compose.prod.yml')
    refute_includes args, File.join(docker_dir, '.env')
    refute_includes args, File.join(docker_dir, 'compose.ci.yml')

    args = wrapper_args(wrapper, bin_dir, 'dev', '--ci', 'config', '--quiet')
    assert_includes args, File.join(docker_dir, 'compose.dev.yml')
    assert_includes args, File.join(docker_dir, 'compose.ci.yml')
    refute_includes args, File.join(docker_dir, 'compose.ci.native.yml')

    args = wrapper_args(wrapper, bin_dir, 'ci', 'config', '--quiet')
    assert_includes args, File.join(docker_dir, 'compose.ci.native.yml')
    refute_includes args, File.join(docker_dir, 'compose.yml')
    assert_equal '/dev/null', args[args.index('--env-file') + 1]

    _output, error, status = Open3.capture3(wrapper_env(bin_dir), 'bash', wrapper, 'prod', '--ci', 'config')
    refute status.success?
    assert_includes error, '--ci is only available for dev'
  end

  private

  def assert_postgres18(services)
    postgres = services.fetch('postgres18')
    assert_equal 'postgres:18-alpine', postgres.fetch('image')
    mount = postgres.fetch('volumes').find { |volume| volume['target'] == '/var/lib/postgresql' }
    refute_nil mount, 'PG 18 must persist its versioned data directory'
    assert_equal File.join(@dir, 'data/postgres18'), mount.fetch('source')
  end

  # Builds talk only to the stack's DinD daemon, and nothing is published
  # beyond the host loopback.
  def assert_jenkins_stack_is_contained(services)
    JENKINS_STACK.each do |name|
      Array(services.fetch(name)['volumes']).each do |volume|
        refute_equal '/var/run/docker.sock', volume['source'], "#{name} must not mount the host Docker socket"
      end
      Array(services.fetch(name)['ports']).each { |port| assert_equal '127.0.0.1', port.fetch('host_ip') }
    end
    (services.keys - %w[docker]).each { |name| refute services.fetch(name)['privileged'], "#{name} must not be privileged" }
    assert_equal 'none', services.dig('jenkins-init', 'network_mode')
  end

  def wrapper_env(bin_dir)
    @env.merge('PATH' => "#{bin_dir}:#{ENV.fetch('PATH')}")
  end

  def wrapper_args(wrapper, bin_dir, *arguments)
    output, error, status = Open3.capture3(wrapper_env(bin_dir), 'bash', wrapper, *arguments)
    assert status.success?, error
    output.lines.map(&:strip)
  end

  def config(mode, infra: false, ci: false, profiles: [])
    files = [ 'compose.yml', "compose.#{mode}.yml" ]
    files << 'compose.infra.yml' if infra
    files << 'compose.ci.yml' if ci
    config_files(files, profiles:)
  end

  def config_files(files, profiles: [])
    output, error, status = render_files(files, profiles:)
    assert status.success?, error
    JSON.parse(output)
  end

  def render(mode, infra: false, profiles: [])
    files = [ 'compose.yml', "compose.#{mode}.yml" ]
    files << 'compose.infra.yml' if infra
    render_files(files, profiles:)
  end

  def render_files(files, profiles: [])
    # A standalone CLI also avoids discovering plugins through user credentials.
    standalone = ENV.fetch('PATH').split(File::PATH_SEPARATOR).any? { |path| File.executable?(File.join(path, 'docker-compose')) }
    command = ENV.fetch('COMPOSE_BIN', standalone ? 'docker-compose' : 'docker compose')
    args = [ *Shellwords.split(command), '--env-file', '/dev/null', '--project-directory', @dir ]
    files.each { |file| args += [ '-f', File.join(@dir, file) ] }
    profiles.each { |profile| args += [ '--profile', profile ] }
    Open3.capture3(@env, *args, 'config', '--format', 'json')
  end
end
