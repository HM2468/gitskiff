namespace :seeder do
  desc 'Create the demo team, users, sprint, tickets and knowledge base (idempotent)'
  task demo: :environment do
    super_admin = User::ADMINS[:SUPER_ADMIN]
    missing = {
      'a super admin (db/seeds/001_admin_user.rb, needs DEFAULT_ADMIN_PASSWORD)' =>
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

    # Git-backed documents are written by Sidekiq once the app is up
    Team::DemoKnowledgeBaseJob.perform_later
    puts '==> Demo knowledge base queued (Team::DemoKnowledgeBaseJob; needs Sidekiq and Gitaly)'
  end
end
