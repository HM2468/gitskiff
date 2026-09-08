# frozen_string_literal: true

module Releases
  class UpdateService < ::Service::RepoBase
    include Concerns

    def call
      return error('Parameter Error') unless params[:release]
      return error('Release does not exist') unless release.present?

      if attach_files.present?
        new_attach_files = attach_files.where.not(id: release.attach_files.ids)
        filenames = new_attach_files.pluck(:name)
        return error('Cannot upload file with the same name') if filenames.length != filenames.uniq.length

        return error('Cannot upload file with the same name') if (release.attach_files.pluck(:name) & filenames).present?
      end

      params[:release][:ref] ||= release.ref

      check_tag_version if release.tag_version != tag_version
      tag = ensure_tag

      release.update!(
        release_params.merge(
          ref: tag.commit.id
        ))

        new_attach_files.update_all(attachable_id: release.id) if new_attach_files&.exists?

      success(payload: { tag:, release: })
    rescue => e
      new_attach_files.destroy_all if new_attach_files&.exists?
      error(e.message)
    end

    private

    def release
      @release ||= repo.releases.find_by_id(params[:id] || params[:release_id])
    end
  end
end
