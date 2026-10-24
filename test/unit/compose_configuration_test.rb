# frozen_string_literal: true

# Standalone: ruby -Itest test/unit/compose_configuration_test.rb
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

  def setup
    FileUtils.mkdir_p(File.join(ROOT, 'tmp'))
    @dir = Dir.mktmpdir('compose-config-', File.join(ROOT, 'tmp'))
    %w[compose.yml compose.dev.yml compose.prod.yml compose.infra.yml].each do |name|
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
    assert_equal (APPLICATIONS + %w[postgres14 redis minio minio-setup mailpit]).sort, services.keys.sort
    %w[rails gitaly-1 git-gate lfsd mcp].each do |name|
      assert_equal "gitskiff/#{name == 'gitaly-1' ? 'gitaly' : name}:dev", services.fetch(name).fetch('image')
    end
    assert_equal 'postgres14', services.dig('rails', 'environment', 'DB_HOST')
    assert_equal 'mailpit', services.dig('rails', 'environment', 'SMTP_ADDRESS')
    assert_equal 'gitskiff.test', services.dig('mcp', 'environment', 'GITSKIFF_HOST')
    assert_equal '2222', services.dig('rails', 'environment', 'GITSKIFF_SSH_PORT')
    assert_equal 'service_completed_successfully', services.dig('rails', 'depends_on', 'minio-setup', 'condition')
    assert_equal 'service_healthy', services.dig('git-gate', 'depends_on', 'gitaly-1', 'condition')
    targets = services.fetch('gateway').fetch('volumes').map { |v| v.fetch('target') }
    assert_includes targets, '/etc/nginx/env/upstreams.conf'
    refute_includes targets, '/etc/nginx/env'
    services.each_value do |service|
      Array(service['ports']).each { |port| assert_equal '127.0.0.1', port.fetch('host_ip') }
    end
  end

  def test_prod_has_no_infrastructure_even_with_legacy_profiles
    @env['COMPOSE_PROFILES'] = 'postgres,redis,minio,mailpit'
    services = config('prod').fetch('services')
    assert_equal APPLICATIONS.sort, services.keys.sort
    assert_equal 'db.example.com', services.dig('rails', 'environment', 'DB_HOST')
    assert_equal 'smtp.example.com', services.dig('rails', 'environment', 'SMTP_ADDRESS')
    assert_equal 'git.example.com', services.dig('mcp', 'environment', 'GITSKIFF_HOST')
    assert_equal '2222', services.dig('rails', 'environment', 'GITSKIFF_SSH_PORT')
    assert_equal 'http://rails:3000', services.dig('mcp', 'environment', 'GITSKIFF_RAILS_URL')
    %w[rails gitaly-1 git-gate lfsd mcp].each do |name|
      refute services.fetch(name).key?('ports'), "#{name} must not publish internal ports"
      assert_equal 'unless-stopped', services.fetch(name).fetch('restart')
    end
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

  def test_optional_database_is_explicit_and_not_published
    services = config('prod', infra: true, profiles: [ 'postgres' ]).fetch('services')
    assert services.key?('postgres14')
    refute services.key?('mailpit')
    refute services.key?('redis')
    refute services.key?('minio')
    refute services.fetch('postgres14').key?('ports')
    assert_equal 'service_healthy', services.dig('rails', 'depends_on', 'postgres14', 'condition')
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

    output, error, status = Open3.capture3(@env.merge('PATH' => "#{bin_dir}:#{ENV.fetch('PATH')}"),
                                         'bash', wrapper, 'dev', 'config', '--quiet')
    assert status.success?, error
    args = output.lines.map(&:strip)
    assert_equal 'compose', args.first
    assert_equal '/dev/null', args[args.index('--env-file') + 1]
    assert_includes args, File.join(docker_dir, 'compose.dev.yml')
    refute_includes args, File.join(docker_dir, 'compose.prod.yml')
    refute_includes args, File.join(docker_dir, '.env')
  end

  private

  def config(mode, **options)
    output, error, status = render(mode, **options)
    assert status.success?, error
    JSON.parse(output)
  end

  def render(mode, infra: false, profiles: [])
    # A standalone CLI also avoids discovering plugins through user credentials.
    standalone = ENV.fetch('PATH').split(File::PATH_SEPARATOR).any? { |path| File.executable?(File.join(path, 'docker-compose')) }
    command = ENV.fetch('COMPOSE_BIN', standalone ? 'docker-compose' : 'docker compose')
    args = [ *Shellwords.split(command), '--env-file', '/dev/null', '--project-directory', @dir,
            '-f', File.join(@dir, 'compose.yml'), '-f', File.join(@dir, "compose.#{mode}.yml") ]
    args += [ '-f', File.join(@dir, 'compose.infra.yml') ] if infra
    profiles.each { |profile| args += [ '--profile', profile ] }
    Open3.capture3(@env, *args, 'config', '--format', 'json')
  end
end
