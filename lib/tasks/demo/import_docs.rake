# frozen_string_literal: true

namespace :demo do
  desc 'Import docs/ into demo-team/gitskiff-docs as Alice and seed mention discussions (idempotent)'
  task import_docs: :environment do
    Seeder::DemoDocs.new.run!
  end
end
