# Rebuild missing ticket creation contributions without emitting notifications.
# Safe to rerun: each ticket creation is counted only once.
namespace :contributions do
  desc 'Backfill ticket creation contributions (including quiet seed records)'
  task backfill_tickets: :environment do
    Ticket.find_each { |ticket| Contribution.collect_by_ticket(ticket) }
  end
end
