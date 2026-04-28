# encoding: utf-8

require 'aws-sdk-s3'
require 'addressable'

class MinioClient
  TIMEOUT = 60 * 3 # 3 minutes
  PRESIGNED_URL_EXPIRES = 3600 # 1 hour

  def upload(path, opts = {})
    bucket = opts[:bucket] || default_bucket
    key    = opts[:key] || build_key(opts[:file_name] || File.basename(path))
    body   = opts[:body] || opts[:content] || File.binread(path)

    s3.put_object(
      bucket:,
      key:,
      body:,
      content_type: opts[:content_type] || detect_content_type(opts[:file_name] || path)
    )

    url = public_url(bucket, key)
    {
      url:,
      file_name:    File.basename(key),
      file_blob_id: File.basename(key, '.*'),
      extension:    File.extname(key).delete('.'),
      group_name:   bucket,
      id:           key
    }
  rescue => e
    Gitskiff::AppLogger.error "MinioClient.upload, path: #{path} error: #{e.message}"
    nil
  end

  def upload_apk(file, type:, expires_at:, file_name: nil, is_private: true)
    bucket = Gitskiff.config.minio.buckets['apk'] || default_bucket
    fname  = file_name || File.basename(file)
    res    = upload(file, bucket:, file_name: fname)
    return unless res

    "#{res[:file_blob_id]}.#{res[:extension]}"
  rescue => e
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}: #{e}"
    nil
  end

  def download(path)
    bucket, key = parse_path(path)
    resp = s3.get_object(bucket:, key:)
    tmpfile = Tempfile.new([ 'minio_download', File.extname(key) ])
    tmpfile.binmode
    tmpfile.write(resp.body.read)
    tmpfile.rewind
    { result: tmpfile, status: true }
  rescue => e
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}: #{e}"
    { result: nil, status: false, error_msg: e.message }
  end

  def delete(path)
    bucket, key = parse_path(path)
    s3.delete_object(bucket:, key:)
    true
  rescue => e
    Gitskiff::AppLogger.error "MinioClient.delete, error: #{e.message}"
    false
  end

  # Returns a presigned URL valid for PRESIGNED_URL_EXPIRES seconds
  def presigned_url(path, expires_in: PRESIGNED_URL_EXPIRES, response_content_disposition: nil)
    bucket, key = parse_path(path)
    params = { bucket:, key:, expires_in: }
    params[:response_content_disposition] = response_content_disposition if response_content_disposition
    presigner.presigned_url(:get_object, **params)
  rescue => e
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}: #{e}"
    nil
  end

  def ensure_bucket(bucket, public_read: false)
    begin
      s3.head_bucket(bucket:)
    rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchBucket
      s3.create_bucket(bucket:)
    end
    set_bucket_public_read(bucket) if public_read
  end

  def set_bucket_public_read(bucket)
    policy = {
      Version: '2012-10-17',
      Statement: [ {
        Effect:    'Allow',
        Principal: '*',
        Action:    [ 's3:GetObject' ],
        Resource:  [ "arn:aws:s3:::#{bucket}/*" ]
      } ]
    }.to_json
    s3.put_bucket_policy(bucket:, policy:)
  rescue => e
    Gitskiff::AppLogger.error "MinioClient.set_bucket_public_read #{bucket}: #{e.message}"
  end

  def public_url(bucket, key)
    "#{endpoint}/#{bucket}/#{key}"
  end

  private

  def s3
    @s3 ||= Aws::S3::Client.new(
      endpoint:,
      access_key_id:     Gitskiff.config.minio['access_key'],
      secret_access_key: Gitskiff.config.minio['secret_key'],
      region:            Gitskiff.config.minio['region'] || 'us-east-1',
      force_path_style:  true
    )
  end

  def presigner
    @presigner ||= Aws::S3::Presigner.new(client: s3)
  end

  def endpoint
    Gitskiff.config.minio['endpoint']
  end

  def default_bucket
    Gitskiff.config.minio.buckets['default']
  end

  def build_key(filename)
    ext  = File.extname(filename)
    base = File.basename(filename, ext).gsub(/[^\w\-.]/, '_')
    "#{SecureRandom.hex(8)}/#{base}#{ext}"
  end

  def parse_path(path)
    # path can be "bucket/key/..." or just "key" (uses default bucket)
    parts = path.to_s.split('/', 2)
    if parts.length == 2 && known_bucket?(parts[0])
      [ parts[0], parts[1] ]
    else
      [ default_bucket, path.to_s ]
    end
  end

  def known_bucket?(name)
    Gitskiff.config.minio.buckets.values.include?(name)
  end

  def detect_content_type(filename)
    ext = File.extname(filename.to_s).downcase
    {
      '.jpg' => 'image/jpeg', '.jpeg' => 'image/jpeg',
      '.png' => 'image/png', '.gif' => 'image/gif',
      '.pdf' => 'application/pdf', '.zip' => 'application/zip',
      '.apk' => 'application/vnd.android.package-archive'
    }[ext] || 'application/octet-stream'
  end
end
