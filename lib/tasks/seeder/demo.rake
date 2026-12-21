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

    # The documents, avatars and demo repository are written after Puma boots:
    # the app server runs the seeds, Gitaly creates the repository, MinIO
    # takes the avatars (the documents themselves are database-backed)
    Seeder::DemoKnowledgeBase.mark_pending!
    puts '==> Demo knowledge base, avatars and repository pending: written once the app server is up (needs Gitaly and MinIO)'
  end

  desc 'Write the demo knowledge-base documents, avatars and repository now (needs the app server, Gitaly and MinIO running)'
  task demo_kb: :environment do
    Seeder::DemoKnowledgeBase.run!
  end
end
