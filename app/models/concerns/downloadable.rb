# encoding: utf-8

require 'minio_client'

module Downloadable
  extend ActiveSupport::Concern

  def get_download_url_with_tmp_token(name: nil, url: nil, disposition: nil)
    filename = name || remote_file_name&.split('/')&.last
    disposition_header = (disposition =~ /attachment/) ? "attachment; filename=\"#{filename}\"" : nil
    MinioClient.new.presigned_url(remote_file_name, response_content_disposition: disposition_header)
  end
end
