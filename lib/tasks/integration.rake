# frozen_string_literal: true

# Shared prerequisite of the three integration suites (api:integration,
# mcp:integration, mail:integration). Rebuilds gitskiff_test from scratch and
# makes sure the integration gitaly and the internal-API stub are up — see
# docs/integration_test_plan.md.
#
# Two ways to run a suite:
#
#   bin/integration-test            # Procfile.test: stub + gitaly + minio as
#                                   # real processes, test task with
#                                   # INTEGRATION_GITALY_EXTERNAL=1
#   bin/rails api:integration       # bare rake: everything below is managed
#                                   # by integration:prepare itself
#
# What integration:prepare does, in order:
#
#   1. fail-fast: gitaly binary built, Redis reachable
#   2. fill ENV with the shared stack secrets (bin/gen-secrets) so the
#      rendered gitaly config, any Procfile-started services and the spawned
#      test runner all share GITSKIFF_INTERNAL_TOKEN
#   3. start the internal-API stub (a background thread here when nothing
#      else serves it) and make sure the integration gitaly is up
#   4. drop / create / migrate / seed gitskiff_test (db:seed loads
#      001-004 plus db/seeds/test.rb: 4 users + e2e-team)
#   5. clear the runtime-settings key so new_namespace_list falls back to
#      the config default
#   6. set INTEGRATION_SUITE so the suite cases know they were started
#      through a rake entry point (they skip under a plain bin/rails test)

require 'socket'

# Helpers for the integration:prepare task. Kept in a module so nothing leaks
# into Object from the rake file.
module IntegrationSuite
  PORT     = ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i
  ROOT     = Rails.root
  STORAGE  = ROOT.join('tmp/integration_repositories')
  HOOKS    = ROOT.join('tmp/integration_hooks')
  LOG_DIR  = ROOT.join('tmp/integration_gitaly_logs')
  BINARY   = ROOT.join('golang/gitaly/_build/bin/gitaly')
  CONFIG   = ROOT.join('tmp/integration_gitaly.toml')
  PIDFILE  = ROOT.join('tmp/pids/gitaly-integration.pid')

  module_function

  def check_prerequisites!
    unless File.executable?(BINARY)
      abort "gitaly binary not found at #{BINARY.relative_path_from(ROOT)} — run golang/build-all.sh first"
    end

    url = ENV['REDIS_URL'] || 'redis://localhost:6379'
    Redis.new(url:).ping
  rescue StandardError => e
    abort "Redis at #{url} is not reachable (#{e.class}): start it first — the suites read runtime settings from it"
  end

  # Evaluates bin/gen-secrets' export lines into ENV. Existing ENV/.env
  # values win (the script echoes them unchanged), so this only fills gaps —
  # the same precedence every Procfile line gets through eval.
  def ensure_secrets!
    out, _err, _status = Open3.capture3('sh', ROOT.join('bin/gen-secrets').to_s, chdir: ROOT.to_s)
    out.each_line do |line|
      match = line.match(/\Aexport ([A-Z_]+)=(.*)\z/)
      next unless match

      ENV[match[1]] ||= match[2].strip
    end
  end

  # ---- internal-API stub --------------------------------------------------
  #
  # Served by the Procfile.test process when present; otherwise started as a
  # thread of this rake process (which stays alive while the spawned test
  # runner works through its files). See
  # lib/integration_tests/internal_api_stub.rb for why it exists.

  def ensure_internal_api_stub!
    return if IntegrationTests::InternalApiStub.port_open?

    IntegrationTests::InternalApiStub.start_background!
    puts "==> internal API stub listening on #{IntegrationTests::InternalApiStub::DEFAULT_PORT} (rake thread)"
  end

  # ---- gitaly lifecycle ----------------------------------------------------

  # Idempotent. With INTEGRATION_GITALY_EXTERNAL=1 (Procfile.test owns the
  # daemon) only waits for the port. Otherwise reuses a reachable gitaly —
  # a rake-spawned one only when its recorded stub URL and token still match,
  # so a config change replaces the daemon instead of silently reusing it —
  # or starts one and leaves it running for the next run (small loopback
  # daemon, same spirit as bin/dev-container).
  def ensure_gitaly!
    # Wiped on every prepare: the DB is rebuilt too, so nothing on disk is
    # reachable anymore. gitaly resolves storage paths per RPC, so a running
    # server does not need a restart for this.
    FileUtils.rm_rf(STORAGE)
    FileUtils.mkdir_p(STORAGE)

    ensure_internal_api_stub!
    stub_url = "http://127.0.0.1:#{IntegrationTests::InternalApiStub::DEFAULT_PORT}"

    if ENV['INTEGRATION_GITALY_EXTERNAL'] == '1'
      wait_for_port!
      puts "==> integration gitaly (Procfile.test) reachable on port #{PORT}"
      return
    end

    pid, configured_url, configured_token = read_pidfile
    rake_started = pid && process_alive?(pid) && gitaly_process?(pid)
    if rake_started && configured_url == stub_url && configured_token == ENV['GITSKIFF_INTERNAL_TOKEN'].to_s
      puts "==> integration gitaly already running on port #{PORT}"
      return
    elsif rake_started
      puts "==> replacing integration gitaly #{pid} (started with stale config)"
      Process.kill('TERM', pid)
      20.times do
        break unless process_alive?(pid)

        sleep 0.25
      end
    elsif port_open?
      # Not ours and not rake-started: a Procfile.test (or manually started)
      # instance rendering the same config — trust and reuse it.
      puts "==> integration gitaly already running on port #{PORT}"
      return
    end

    render_config!
    render_hooks!
    FileUtils.rm_f(PIDFILE)
    FileUtils.mkdir_p(ROOT.join('tmp/pids'))

    pid = Process.spawn(ENV.to_h, BINARY.to_s, CONFIG.to_s,
                        out: LOG_DIR.join('gitaly-integration.log').to_s,
                        err: LOG_DIR.join('gitaly-integration.log').to_s)
    File.write(PIDFILE, [ pid, stub_url, ENV['GITSKIFF_INTERNAL_TOKEN'].to_s ].join("\n"))
    wait_for_port!
    puts "==> integration gitaly started (pid #{pid}, port #{PORT}, internal API #{stub_url})"
  end

  def render_config!
    FileUtils.mkdir_p(LOG_DIR)
    # Rendered from the dev template with integration overrides.
    # GITSKIFF_RAILS_URL points at the internal-API stub; the auth token is
    # whatever bin/gen-secrets / .env provided (the same value Rails uses —
    # see lib/gitaly_client.rb).
    overrides = {
      'GITALY_LISTEN_ADDR'  => "127.0.0.1:#{PORT}",
      'GITALY_STORAGE_NAME' => '127.0.0.1',
      'GITALY_STORAGE_PATH' => STORAGE.to_s,
      'GITALY_LOG_DIR'      => LOG_DIR.to_s,
      'GITSKIFF_HOOK_DIR'   => HOOKS.to_s,
      'GITSKIFF_RAILS_URL'  => "http://127.0.0.1:#{IntegrationTests::InternalApiStub::DEFAULT_PORT}"
    }
    template = File.read(ROOT.join('golang/gitaly/gitaly.toml.tmpl'))
    rendered = Open3.capture3(overrides, 'envsubst', stdin_data: template).first
    File.write(CONFIG, rendered)
  end

  # The custom-hooks tree for the integration gitaly: pre-receive / update
  # configs pointing at the stub, post-receive as a no-op (see
  # bin/render-integration-hooks).
  def render_hooks!
    system(ROOT.join('bin/render-integration-hooks').to_s, HOOKS.to_s,
           "http://127.0.0.1:#{IntegrationTests::InternalApiStub::DEFAULT_PORT}",
           err: File::NULL) || abort('bin/render-integration-hooks failed (is golang/git-hook built?)')
  end

  # [pid, stub_url, token] this task recorded, or nils
  def read_pidfile
    return [nil, nil, nil] unless File.exist?(PIDFILE)

    pid, url, token = File.read(PIDFILE).split("\n")
    [Integer(pid, 10), url, token]
  rescue StandardError
    [nil, nil, nil]
  end

  def process_alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::EPERM
    true
  rescue StandardError
    false
  end

  # Guards the TERM above against a recycled pid naming an unrelated process
  def gitaly_process?(pid)
    system('ps', '-o', 'command=', '-p', pid.to_s, out: File::NULL) &&
      `ps -o command= -p #{pid.to_i}`.include?('gitaly')
  end

  def port_open?
    TCPSocket.new('127.0.0.1', PORT).close
    true
  rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
    false
  end

  def wait_for_port!
    60.times do
      return if port_open?

      sleep 0.5
    end
    abort "integration gitaly did not come up on port #{PORT} — see #{LOG_DIR.join('gitaly-integration.log')}"
  end

  def rebuild_test_db!
    env = { 'RAILS_ENV' => 'test' }
    %w[db:drop db:create db:migrate db:seed].each do |task|
      puts "==> RAILS_ENV=test bin/rails #{task}"
      system(env, RbConfig.ruby, ROOT.join('bin/rails').to_s, task) || abort("bin/rails #{task} failed")
    end
  end

  def clear_runtime_settings!
    Redis.new(url: ENV['REDIS_URL'] || 'redis://localhost:6379')
         .del(Setting::REDIS_NEW_NAMESPACE_KEY)
  end
end

namespace :integration do
  desc 'Rebuild gitskiff_test and make sure the integration gitaly + internal-API stub are up'
  task prepare: :environment do
    # Lets IntegrationTests::TestCase know this run came through a suite entry
    # point; without it every case skips (protection for plain bin/rails test)
    ENV['INTEGRATION_SUITE'] = '1'
    IntegrationSuite.check_prerequisites!
    IntegrationSuite.ensure_secrets!
    IntegrationSuite.ensure_gitaly!
    IntegrationSuite.rebuild_test_db!
    IntegrationSuite.clear_runtime_settings!
    puts '==> integration:prepare done'
  end
end
