# First-install data, run once per database: the preset seeds (db/seeds/*.rb:
# admin account, ticket presets, team roles) and then the demo content
# (`seeder:demo`). Hooked onto db:migrate below — the docker entrypoint runs it
# on every start — rather than shipped as a migration: on an empty database
# db:migrate loads db/schema.rb and marks every migration as run.
#
# "Once" is a marker in ar_internal_metadata, written when the demo team exists
# or the database already had a team before (an existing instance; run
# `seeder:demo` there by hand). Demo data a user deleted does not come back,
# and a dropped database starts over. Without the marker (e.g.
# DEFAULT_ADMIN_PASSWORD was not set yet) the next db:migrate tries again.
# Failures are reported, never raised: a deployment must not be blocked by
# sample data.
namespace :seeder do
  desc 'Seed a new database once: preset seeds and demo data'
  task install: :environment do
    marker   = 'gitskiff_install_seeded_at'
    metadata = ActiveRecord::Base.connection_pool.internal_metadata
    next if metadata[marker].present?

    if Team.exists?
      puts '==> Install seeds skipped: not a new database (teams exist); run bin/rails seeder:demo to add the demo data'
    else
      Rails.application.load_seed
      Rake::Task['seeder:demo'].invoke
      next unless Team.exists?
    end
    metadata[marker] = Time.current.iso8601
  rescue StandardError => e
    puts "==> Install seeds FAILED, retried on the next db:migrate: #{e.class}: #{e.message}"
  end
end

unless Rails.env.test?
  Rake::Task['db:migrate'].enhance { Rake::Task['seeder:install'].invoke }
end
