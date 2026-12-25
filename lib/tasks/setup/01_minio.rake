namespace :setup do
  desc 'Create MinIO buckets with correct access policies (idempotent, safe to re-run)'
  task minio: :environment do
    unless Gitskiff.config.minio['enabled']
      puts 'MinIO is disabled, skipping.'
      next
    end

    client  = MinioClient.new
    buckets = Gitskiff.config.minio.buckets

    private_buckets = %w[attach code lfs]
    public_buckets  = %w[images avatar]

    private_buckets.each do |key|
      next unless buckets[key]
      client.ensure_bucket(buckets[key])
      puts "bucket ready (private): #{buckets[key]}"
    end

    public_buckets.each do |key|
      next unless buckets[key]
      client.ensure_bucket(buckets[key], public_read: true)
      puts "bucket ready (public):  #{buckets[key]}"
    end

    # The bucket bin/dev's gitaly writes repository backups to. Development
    # only: a deployment keeps its backups on another machine, never in the
    # MinIO next to it (docker/config.example.yml repository_backup).
    if Rails.env.development?
      client.ensure_bucket('gitskiff-gitaly-backups')
      puts 'bucket ready (private): gitskiff-gitaly-backups'
    end

    puts 'Done.'
  end
end
