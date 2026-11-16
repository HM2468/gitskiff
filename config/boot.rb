# Every Ruby process (web, Sidekiq, runner, console, tests) runs in UTC, so
# Time.now / Date.today never depend on the host clock's zone. Times are shown
# in the viewer's browser zone by the local-time Stimulus controller.
ENV['TZ'] = 'UTC'

ENV['BUNDLE_GEMFILE'] ||= File.expand_path('../../Gemfile', __FILE__)

require 'bundler/setup' # Set up gems listed in the Gemfile.

require 'bootsnap/setup'
