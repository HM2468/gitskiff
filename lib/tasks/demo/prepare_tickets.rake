# frozen_string_literal: true

namespace :demo do
  desc 'Prepare demo ticket ownership, collaborators, backlog, notifications and long descriptions'
  task prepare_tickets: :environment do
    team = Team.find_by!(path: 'demo-team')
    Seeder::DemoTicketData.new(team).reconcile!
    Seeder::DemoTicketNotifications.new(team).run!

    # Formerly the standalone demo:refresh_ticket_descriptions task: expand
    # the eleven known demo titles whose descriptions are still short. Long or
    # manually edited descriptions are left alone, so reruns are no-ops.
    count = 0
    Team.transaction do
      team.tickets.find_each do |ticket|
        next unless Seeder::DemoTicketDescriptions::DETAILS.key?(ticket.title)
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
