# frozen_string_literal: true

# A file at a ref. Text content is returned as-is (`encoding: text`), anything
# else base64-encoded. Content is capped at GitObject::Blob::MAX_DATA_DISPLAY_SIZE
# (`truncated: true` when cut); fetch raw bytes with Accept: application/octet-stream.
class BlobSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :name, :path, :size, :mode, :commit_id
  attribute(:sha)       { |b| b.id }
  attribute(:binary)    { |b| !b.text? }
  attribute(:truncated) { |b| b.truncated? }
  attribute(:encoding)  { |b| b.text? ? 'text' : 'base64' }
  attribute(:content)   { |b| b.text? ? b.data : Base64.strict_encode64(b.data.to_s) }
  attribute(:lfs) do |b|
    next nil unless b.lfs_pointer?

    { oid: b.lfs_oid, size: b.lfs_size }
  end
  attribute(:html_url) do |b|
    b.repo && repo_html_url(b.repo, "/blob/#{b.id}?#{ { ref: b.commit_id, path: b.path }.to_query }")
  end
end
