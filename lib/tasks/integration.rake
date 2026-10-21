# frozen_string_literal: true

# Database preparation for test runs under Procfile.test — see
# docs/integration_test_plan.md.
#
# The contract (docs/testing.md "How tests run"):
#   * `bin/rails test …` is THE runner for every test, integration suites
#     included (RAILS_ENV=test, so config/environments/test.rb governs).
#   * Dependencies (internal-API stub, integration gitaly, minio) are
#     processes of Procfile.test, started by bin/integration-test and killed
#     by foreman when the test process exits.
#   * integration:db runs inside the Procfile.test test process before the
#     tests: it waits for the gitaly, then rebuilds gitskiff_test from
#     scratch (drop / create / migrate / seed — an empty database
#     initialized through the migrations, then db/seeds: presets 001–004
#     plus test.rb, which reuses the demo base db/seeds/demo/00–02 and adds
#     the test extras) and clears the runtime-settings cache key and the
#     Rails cache.

require 'socket'

# Helpers for the integration:db task. Kept in a module so nothing leaks
# into Object from the rake file.
module IntegrationSuite
  PORT = ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i
  ROOT = Rails.root

  module_function

  def wait_for_gitaly!
    60.times do
      return if port_open?

      sleep 0.5
    end
    abort "integration gitaly did not come up on port #{PORT} — is bin/integration-test (Procfile.test) running?"
  end

  def wait_for_lfsd!
    port = ENV.fetch('INTEGRATION_LFS_PORT', '9995').to_i
    60.times do
      begin
        TCPSocket.new('127.0.0.1', port).close
        return
      rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
        sleep 0.5
      end
    end
    abort "integration lfsd did not come up on port #{port} — see tmp/integration_lfsd_logs/lfsd.log and tmp/integration_lfsd.ini"
  end

  def port_open?
    TCPSocket.new('127.0.0.1', PORT).close
    true
  rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
    false
  end

  def rebuild_test_db!
    env = { 'RAILS_ENV' => 'test' }
    %w[db:drop db:create db:migrate db:seed].each do |task|
      puts "==> RAILS_ENV=test bin/rails #{task}"
      system(env, RbConfig.ruby, ROOT.join('bin/rails').to_s, task) || abort("bin/rails #{task} failed")
    end
  end

  # lfsd owns a separate PostgreSQL database and auto-migrates its tables on
  # startup. Procfile.test keeps it behind a start marker until this method
  # has recreated the DB, so it cannot reconnect to the previous run mid-drop.
  def rebuild_lfs_db!
    name = 'gitskiff_lfs_test'
    conn = ActiveRecord::Base.connection
    conn.execute("DROP DATABASE IF EXISTS #{name}")
    conn.execute("CREATE DATABASE #{name}")
    minio = MinioClient.new
    60.times do
      break if minio.available?

      sleep 0.5
    end
    abort 'integration MinIO did not come up on port 9100' unless minio.available?
    minio.ensure_bucket(Gitskiff.config.minio.buckets['lfs'])
    FileUtils.touch(Rails.root.join('tmp/integration_lfsd.start'))
    wait_for_lfsd!
  end

  def clear_runtime_settings!
    Redis.new(url: ENV['REDIS_URL'] || 'redis://localhost:6379')
         .del(Setting::REDIS_NEW_NAMESPACE_KEY)
  end

  # The test cache store persists across runs (tmp/cache) while the rebuilt
  # database restarts every id: keys derived from ids — e.g. the daily
  # AccessLog dedup — would otherwise match rows of a previous run and
  # silently skip their writes.
  def clear_app_cache!
    Rails.cache.clear
  end
end

namespace :integration do
  desc 'Wait for the Procfile.test gitaly, then rebuild gitskiff_test (drop/create/migrate/seed + demo fixtures)'
  task db: :environment do
    IntegrationSuite.wait_for_gitaly!
    IntegrationSuite.rebuild_test_db!
    IntegrationSuite.rebuild_lfs_db!
    IntegrationSuite.clear_runtime_settings!
    IntegrationSuite.clear_app_cache!
    puts '==> integration:db done'
  end
end
