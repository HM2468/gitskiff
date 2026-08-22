#!/usr/bin/env rake
# Add your own tasks in files placed in lib/tasks ending in .rake,
# for example lib/tasks/capistrano.rake, and they will automatically be available to Rake.

require File.expand_path('../config/application', __FILE__)

def default_url_options
  {
    host: Gitskiff.config.gitskiff.host,
    protocol: Gitskiff.config.gitskiff.protocol
  }
end

$stdout.sync = true
Gitskiff::Application.load_tasks

# Tests share the development database by default (see config/database.yml);
# neutralize db:test:prepare so `bin/rails test` can never purge/reload it.
if Rake::Task.task_defined?('db:test:prepare')
  Rake::Task['db:test:prepare'].clear
  task 'db:test:prepare' do
    # no-op: the shared database schema must not be touched by the test task
  end
end
