# Puma config for production, installed in the rails image as
# /home/git/puma.rb (outside the source tree, so a bind-mounted source does
# not hide it) and started by entrypoint.sh. Local development uses
# config/puma.rb. Sizing comes from the service environment, see
# docker/config.example.yml.
environment ENV.fetch('RAILS_ENV', 'production')
bind "tcp://0.0.0.0:#{ENV.fetch('PORT', 3000)}"

threads_count = Integer(ENV.fetch('RAILS_MAX_THREADS', 5))
threads threads_count, threads_count

# Cluster mode, one worker per CPU core. preload_app! boots the app once in
# the master and forks the workers from it (copy-on-write memory sharing);
# Rails reconnects ActiveRecord / Redis in the forked workers by itself.
workers Integer(ENV.fetch('WEB_CONCURRENCY', 2))
preload_app!

# Graceful stop (SIGTERM from docker stop): workers get this long to finish
# in-flight requests; keep it below the service's stop_grace_period
worker_shutdown_timeout 25

# Writes the demo knowledge base left pending by seeder:install (needs the
# app server up, so not in db:migrate); returns at once, see Seeder::DemoKnowledgeBase
after_booted { Seeder::DemoKnowledgeBase.start_if_pending }

pidfile '/run/gitskiff/puma/server.pid'
state_path '/run/gitskiff/puma/server.state'
