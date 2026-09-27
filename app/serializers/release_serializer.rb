# frozen_string_literal: true

# A repository release; `detail` adds the Markdown notes and attachments.
class ReleaseSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :title, :tag_version, :ref, :created_at, :updated_at
  attribute(:prerelease) { |r| r.is_prerelease? }
  one :author, resource: UserSerializer
  attribute(:html_url)   { |r| repo_html_url(r.repo, "/releases/#{r.id}") }

  trait :detail do
    attributes :description
    attribute(:zip_url)    { |r| r.zip_download_url }
    attribute(:tar_gz_url) { |r| r.tar_gz_download_url }
    attribute :attachments do |r|
      r.attach_files.map do |file|
        { id: file.id, name: file.name, size: file.size, download_url: file.download_url }
      end
    end
  end
end
