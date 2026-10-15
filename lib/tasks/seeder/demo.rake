namespace :seeder do
  desc 'Create the demo team, users, sprint, tickets and knowledge base (idempotent)'
  task demo: :environment do
    super_admin = User::ADMINS[:SUPER_ADMIN]
    missing = {
      'a super admin (db/seeds/001_admin_user.rb)' =>
        User.where('role & ? = ?', super_admin, super_admin).exists?,
      'the system ticket types (db/seeds/002_ticket_data.rb)' =>
        TicketType.where(team_id: nil, is_system: true).exists?,
      'the system team roles (db/seeds/003_team_roles.rb)' =>
        TeamRole.where(team_id: nil).exists?
    }.reject { |_, present| present }.keys

    if missing.any?
      puts "==> Demo data SKIPPED, missing #{missing.join(', ')}"
      next
    end

    dir = Rails.root.join('db/seeds/demo')
    ActiveRecord::Base.transaction do
      %w[00_context 01_users 02_team 03_sprint_tickets].each { |name| load dir.join("#{name}.rb") }
    end

    # Git-backed documents need the app server, avatars need MinIO: both written after Puma boots
    Seeder::DemoKnowledgeBase.mark_pending!
    puts '==> Demo knowledge base and avatars pending: written once the app server is up (needs Gitaly and MinIO)'
  end

  desc 'Write the demo knowledge-base documents and avatars now (needs the app server, Gitaly and MinIO running)'
  task demo_kb: :environment do
    Seeder::DemoKnowledgeBase.run!
  end
end
