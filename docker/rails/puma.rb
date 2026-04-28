# config/puma.rb (local dev friendly)
port ENV.fetch("PORT", 3000)
environment ENV.fetch("RAILS_ENV", "production")

threads_count = Integer(ENV.fetch("RAILS_MAX_THREADS", 2))
threads threads_count, threads_count

workers Integer(ENV.fetch("WEB_CONCURRENCY", 1))

preload_app! if ENV.fetch("WEB_CONCURRENCY", "1").to_i > 1

worker_timeout 180
plugin :tmp_restart

pidfile "/run/gitskiff/puma/server.pid"
state_path "/run/gitskiff/puma/state"
