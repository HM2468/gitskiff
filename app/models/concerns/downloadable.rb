# encoding: utf-8

require 'minio_client'

module Downloadable
  extend ActiveSupport::Concern

  def get_download_url_with_tmp_token(name: nil, url: nil, disposition: nil, expires_in: MinioClient::PRESIGNED_URL_EXPIRES)
    path = resolve_minio_path(remote_file_name, url)
    filename = name || path&.split('/')&.last
    disposition_header = (disposition =~ /attachment/) ? "attachment; filename=\"#{filename}\"" : nil
    MinioClient.new.presigned_url(path, expires_in:, response_content_disposition: disposition_header)
  end

  private

  # remote_file_name may be stored without bucket prefix for legacy records.
  # Fall back to extracting the path from the public url field.
  def resolve_minio_path(remote, public_url)
    return remote if remote.present? && remote.include?('/')
    return remote if public_url.blank?
    uri = URI.parse(public_url)
    # Strip leading slash; result is "bucket/key/..."
    uri.path.delete_prefix('/')
  rescue URI::InvalidURIError
    remote
  end
end
