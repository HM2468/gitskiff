# frozen_string_literal: true

# Generates zip and tar.gz source archives for a release, uploads each to the
# MinIO code bucket, creates an AttachFile record, and links it back to the
# release via zip_attach_file_id / tar_gz_attach_file_id.
class Releases::ArchiveJob < ApplicationJob
  queue_as :common
  sidekiq_options retry: 3

  FORMAT_FIELD = { 'zip' => :zip_attach_file_id, 'tar.gz' => :tar_gz_attach_file_id }.freeze

  def perform(release_id)
    release = Release.find_by(id: release_id)
    return unless release

    repo      = release.repo
    commit_id = release.ref
    bucket    = Gitskiff.config.minio.buckets['code']
    client    = MinioClient.new
    # Like every other upload path: the bucket may not exist yet on a fresh
    # MinIO (e.g. a brand-new deployment), and #upload swallows the
    # NoSuchBucket error into a nil result.
    client.ensure_bucket(bucket)

    FORMAT_FIELD.each do |format, field|
      next if release.send(field).present?

      archive = Gitskiff::RepositoryArchive.new(repo, commit_id, format)
      archive.archive unless archive.archived?

      filename = "#{repo.path}-#{release.tag_version}.#{format}"
      key      = "#{repo.id}/#{commit_id}.#{format}"
      file_size = File.size(archive.archive_path)

      res = client.upload(
        archive.archive_path,
        bucket:,
        key:,
        content_type: format == 'zip' ? 'application/zip' : 'application/gzip'
      )

      FileUtils.rm_f(archive.archive_path)
      next unless res

      af = AttachFile.create!(
        name:             filename,
        ext:              ".#{format}",
        size:             file_size,
        remote_file_name: "#{bucket}/#{key}",
        url:              res[:url],
        repo_id:          repo.id,
        team_id:          repo.team_id,
        user_id:          release.author_id,
        attachable:       release
      )

      release.update_column(field, af.id)
    rescue => e
      Gitskiff::AppLogger.error "Releases::ArchiveJob: release=#{release_id} format=#{format} error=#{e.message}"
      raise
    end
  end
end
