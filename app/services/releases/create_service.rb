# frozen_string_literal: true

module Releases
  class CreateService < ::Service::RepoBase
    include Concerns

    def call
      return error('Parameter Error') unless params[:release]

      if attach_files.present?
        filenames = attach_files.pluck(:name)
        return error('Cannot upload file with the same name') if filenames.length != filenames.uniq.length
      end

      check_tag_version
      tag = ensure_tag

      release = repo.releases.create!(
        release_params.merge(
          ref: tag.commit.id,
          author_id: current_user.id
        ))

      attach_files.update_all(attachable_id: release.id) if attach_files.present?

      if MinioClient.new.available?
        Releases::ArchiveJob.perform_later(release.id)
      else
        Gitskiff::AppLogger.error "ReleaseArchiveWorker skipped for release=#{release.id}: MinIO unavailable"
      end

      success(payload: { tag:, release: }, message: 'Create release successful')
    rescue => e
      attach_files.destroy_all if attach_files.present?
      error(e.message)
    end
  end
end
