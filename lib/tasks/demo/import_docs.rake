# frozen_string_literal: true

namespace :demo do
  desc 'Import docs/ as Alice and prepare demo ticket discussions (idempotent)'
  task import_docs: :environment do
    Seeder::DemoDocs.new.run!
  end
end
