desc 'Seed rake of admin user for Gitskiff project'

namespace :seeder do
  task init_admin_user:  :environment do
    create_admin_user!
  end

  def create_admin_user!
    puts 'beginning to init admin user'

    unless User.where(role: 65535).exists?
      email = ENV['EMAIL']
      email = email == 'N' ? 'admin@user.noreply.gitskiff.com' : email&.gsub("\n", '')

      if email.blank?
        puts 'faile(admin user): Missing email address when creating administrator'
        exit
      end

      User.transaction do
        user = User.create!(
          email: 'admin@user.noreply.gitskiff.com',
          name: 'Administrator',
          username: 'administrator',
          password: 'admin123456',
          password_confirmation: 'admin123456',
          confirmed_at: Time.now
        )
        user.update_columns(role: 65535, admin: true, email:)

        unless user.email.end_with?(Email::VIRTUAL)
          user.emails.create!(email: user.email, state: :confirmed, confirmed_at: Time.now)
        end
      end
    end

    puts 'done(admin user)'
  end
end
