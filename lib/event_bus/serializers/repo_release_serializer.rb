# frozen_string_literal: true

module EventBus
  module Serializers
    class RepoReleaseSerializer < Base
      include Entities::Base

      private

      def build_subject
        release = event.subject
        return nil unless release
        {
          'type'       => 'Release',
          'id'         => release.id,
          'tag':       release.try(:tag_version),
          'title':     release.try(:title),
          'body':      release.try(:description),
          'repo':      Entities::RepoEntity.build(release.repo),
          'url':       repo_release_url(*repo_params(release.repo), release.id),
          'created_at': release.created_at&.iso8601
        }
      end
    end
  end
end
