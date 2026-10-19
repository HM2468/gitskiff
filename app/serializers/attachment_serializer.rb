# frozen_string_literal: true

# A file attached to a repo release, repo issue, team ticket or knowledge
# base doc (FileAttachment in the OpenAPI document). download_url is a
# signed URL with a short lifetime, so list responses presign per item.
class AttachmentSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :name, :size, :download_url, :created_at, :updated_at
  one :user, key: :uploader, resource: UserSerializer
end
