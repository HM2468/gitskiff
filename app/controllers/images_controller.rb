# frozen_string_literal: true

class ImagesController < ApplicationController
  skip_before_action :authenticate_user!, only: :download, raise: false

  def download
    filepath = params[:filepath].to_s
    parts  = filepath.split('/', 2)
    bucket = parts[0]
    key    = parts[1]

    return head :not_found if bucket.blank? || key.blank?

    result = MinioClient.new.download("#{bucket}/#{key}")
    return head :not_found unless result[:status]

    file = result[:result]
    send_data file.read,
              type:        detect_content_type(key),
              disposition: 'inline',
              filename:    File.basename(key)
  ensure
    file&.close
    file&.unlink rescue nil
  end

  private

  def detect_content_type(filename)
    case File.extname(filename.to_s).downcase
    when '.jpg', '.jpeg' then 'image/jpeg'
    when '.png'          then 'image/png'
    when '.gif'          then 'image/gif'
    when '.webp'         then 'image/webp'
    when '.svg'          then 'image/svg+xml'
    when '.pdf'          then 'application/pdf'
    else 'application/octet-stream'
    end
  end
end
