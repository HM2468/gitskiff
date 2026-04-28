# frozen_string_literal: true

module Releases
  module Concerns
    def ensure_tag
      tag = repo.repository.find_tag(tag_version)
      if tag
        Event.update_ref_event_data(repo, tag, release: true)
        return tag
      end

      unless Gitskiff::GitRefValidator.validate(tag_version)
        raise ArgumentError, 'Invalid tag name'
      end

      new_tag = repo.repository.add_tag(tag_version, current_user, ref)
      raise ('Failed to create tag:' + tag_version) unless new_tag

      Event.create_ref_event(repo, current_user, new_tag, 'add', 'refs/tags', release: true)

      new_tag
    rescue Gitskiff::Git::Repository::TagExistsError, Gitskiff::Git::Repository::InvalidRef
      raise ('Failed to create tag:' + tag_version)
    end

    def check_tag_version
      release = repo.releases.find_by_tag_version(tag_version)
      raise 'Verification error, the tag already exists in the release' if release
    end

    def attach_files
      return @attach_files if defined?(@attach_files)
      @attach_files = current_user.attach_files.where(id: attach_id_array) if attach_id_array.present?
    end

    def tag_version
      params[:release][:tag_version]
    end

    def ref
      params[:release][:ref]
    end

    def release_params
      params[:release].slice(:title, :description, :tag_version, :release_type, :ref)
    end

    def attach_id_array
      params[:attach_id_array]
    end
  end
end
