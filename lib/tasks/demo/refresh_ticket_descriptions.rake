# frozen_string_literal: true

namespace :demo do
  desc 'Expand short seeded demo-team ticket descriptions without resetting demo data'
  task refresh_ticket_descriptions: :environment do
    team = Team.find_by!(path: 'demo-team')
    count = 0
    Team.transaction do
      team.tickets.find_each do |ticket|
        next unless Seeder::DemoTicketDescriptions::DETAILS.key?(ticket.title)
        # Preserve expanded or manually written long descriptions on repeat runs.
        next if ticket.description.to_s.split.size >= 200

        ticket.skip_notify = true
        ticket.description = Seeder::DemoTicketDescriptions.expand(
          title: ticket.title, introduction: ticket.description.to_s
        )
        ticket.save!
        count += 1
      end
    end
    puts "==> Expanded #{count} short demo ticket descriptions (no notifications)"
  end
end
