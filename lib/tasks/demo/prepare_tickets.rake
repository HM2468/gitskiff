# frozen_string_literal: true

namespace :demo do
  desc 'Prepare demo ticket ownership, collaborators, backlog and 22 Alice comment notifications'
  task prepare_tickets: :environment do
    team = Team.find_by!(path: 'demo-team')
    Seeder::DemoTicketData.new(team).reconcile!
    Seeder::DemoTicketNotifications.new(team).run!
  end
end
