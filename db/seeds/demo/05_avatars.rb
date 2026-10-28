# Demo avatars: the super admin, the demo users, the CI bot user
# (db/seeds/005_ci_bot_user.rb) and the demo team get the pictures in
# db/seeds/demo/avatars, uploaded to MinIO like a user upload. A missing
# picture file is skipped.
#
# MinIO may not be up while db:migrate runs, so this runs with the
# knowledge-base documents after Puma boots (Seeder::DemoKnowledgeBase),
# which retries on an error. Only blank avatars are set: a rerun skips the
# ones already uploaded and keeps an avatar a user changed.

puts '==> Seeding demo avatars...'

raise 'MinIO is unavailable' unless MinioClient.new.available?

dir = Rails.root.join('db/seeds/demo/avatars')
users = DemoSeed.users
avatars = {
  DemoSeed.admin      => 'admin.jpeg',
  users['demo-alice'] => 'alice.jpeg',
  users['demo-bob']   => 'bob.jpeg',
  users['demo-carol'] => 'carol.jpeg',
  User.find_by(username: 'jenkins-ci') => 'jenkins-ci.png',
  DemoSeed.team       => 'team-avatar.jpg'
}

avatars.each do |record, filename|
  next if record.nil? || record.avatar.present?
  next DemoSeed.log("skipped #{filename} (no such file)") unless dir.join(filename).file?

  label = record.is_a?(Team) ? record.path : record.username
  File.open(dir.join(filename), 'rb') do |io|
    type = File.extname(filename) == '.png' ? 'image/png' : 'image/jpeg'
    file = ActionDispatch::Http::UploadedFile.new(tempfile: io, filename:, type:)
    raise "uploading the avatar of #{label} failed" unless record.upload_avatar(file)
  end
  DemoSeed.log "set avatar of #{label}"
end
