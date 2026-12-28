# frozen_string_literal: true

namespace :search do
  namespace :tickets do
    desc 'Backfill team ticket search snapshots; optionally restrict to team_id'
    task :backfill, [ :team_id ] => :environment do |_task, args|
      raw = args[:team_id]
      team_id = Integer(raw, exception: false) if raw.present?
      abort 'team_id must be a positive integer' if raw.present? && (!team_id || team_id <= 0)

      total = Search::TicketIndexer.backfill(team_id:) { |count| puts "Indexed #{count} tickets" }
      puts "Ticket search backfill complete: #{total} tickets"
    end
  end
end
