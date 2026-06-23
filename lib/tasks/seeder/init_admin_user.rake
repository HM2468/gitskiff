namespace :seeder do
  desc 'Initialize the system administrator account'
  task init_admin_user: :environment do
    load Rails.root.join('db/seeds/004_admin_user.rb')
  end
end
