# Puma config for local development (bin/dev, rails s). Production uses
# docker/rails/puma.rb, installed in the rails image.
port ENV.fetch('PORT', 3000)
environment ENV.fetch('RAILS_ENV', 'development')

threads_count = Integer(ENV.fetch('RAILS_MAX_THREADS', 5))
threads threads_count, threads_count

# 0 = single mode: one process, so code reloading and debuggers just work
workers Integer(ENV.fetch('WEB_CONCURRENCY', 0))

# Long enough to sit on a debugger breakpoint in cluster mode
worker_timeout 180

# touch tmp/restart.txt restarts the server
plugin :tmp_restart

# Writes the demo knowledge base left pending by seeder:install (needs the
# app server up, so not in db:migrate); returns at once, see Seeder::DemoKnowledgeBase
after_booted { Seeder::DemoKnowledgeBase.start_if_pending }

pidfile ENV.fetch('PIDFILE', 'tmp/pids/server.pid')
state_path ENV.fetch('PUMA_STATE', 'tmp/pids/puma.state')
