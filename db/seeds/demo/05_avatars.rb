# Demo avatars: every picture in db/seeds/demo/avatars is named after the
# account it belongs to, <username>.jpeg for a user (the super admin, the
# demo users, the CI bot user of db/seeds/005_ci_bot_user.rb) or
# <team path>.jpeg for a team, and is uploaded to MinIO like a user upload.
# A picture whose account does not exist (e.g. ADMIN_USERNAME renamed the
# super admin) is skipped.
#
# MinIO may not be up while db:migrate runs, so this runs with the
# knowledge-base documents after Puma boots (Seeder::DemoKnowledgeBase),
# which retries on an error. Only blank avatars are set: a rerun skips the
# ones already uploaded and keeps an avatar a user changed.

puts '==> Seeding demo avatars...'

raise 'MinIO is unavailable' unless MinioClient.new.available?

Dir[Rails.root.join('db/seeds/demo/avatars/*.jpeg')].sort.each do |path|
  name = File.basename(path, '.jpeg')
  record = User.find_by(username: name) || Team.find_by(path: name)
  next DemoSeed.log("skipped #{File.basename(path)} (no account #{name})") if record.nil?
  next if record.avatar.present?

  File.open(path, 'rb') do |io|
    file = ActionDispatch::Http::UploadedFile.new(tempfile: io, filename: File.basename(path), type: 'image/jpeg')
    raise "uploading the avatar of #{name} failed" unless record.upload_avatar(file)
  end
  DemoSeed.log "set avatar of #{name}"
end
