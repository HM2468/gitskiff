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
