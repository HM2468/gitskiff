# frozen_string_literal: true

require_relative '../test_helper'

# Editor helpers shared by every Markdown form: the preview endpoints, staged
# uploads, Markdown image / video assets and "upload now, attach later"
# attachments. Files land in the test stack's MinIO.
class MarkdownUploadsIntegrationTest < IntegrationTests::TestCase
  PNG = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')

  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-md-uploads') }

  def png_upload(name = 'itest.png') = upload_file(PNG, filename: name, content_type: 'image/png')
  def text_upload(name = 'itest.txt') = upload_file('itest upload', filename: name, content_type: 'text/plain')
  def outsider = @outsider ||= IntegrationTests::Fixtures.create_user('itest-md-uploads')

  # Drops what alice's staging session on the repository keeps in Redis
  def forget_staging_session
    key = Files::CleanupUploadsJob.redis_key(alice.id, 'Repo', repo.id)
    Sidekiq.redis { |r| r.del(key, "#{key}:scheduled") }
  end

  # ---- preview ------------------------------------------------------------

  def test_markdown_preview_renders_and_sanitizes
    sign_in alice
    post '/preview/markdown', params: { content: "# itest heading\n\n<script>alert(1)</script>\n\n[x](javascript:alert(1))" }
    assert_response :success
    assert_select 'h1', text: 'itest heading'
    assert_select 'script', 0
    refute_includes response.body, 'javascript:'
  end

  def test_editor_preview_highlights_by_filename
    sign_in alice
    post '/preview/editor', params: { filename: 'itest.rb', content: "def itest\n  '<b>'\nend\n" }
    assert_response :success
    assert_select '.blob-code-view .highlight'
    assert_includes response.body, 'itest'
    refute_includes response.body, '<b>', 'code is escaped, not rendered'
  end

  def test_preview_requires_login
    post '/preview/markdown', params: { content: '# itest' }
    assert_response :redirect, 'anonymous users are sent to log in'
    post '/preview/editor', params: { filename: 'itest.rb', content: 'itest' }
    assert_response :redirect, 'anonymous users are sent to log in'
  end

  # ---- staged uploads -------------------------------------------------------

  def test_stage_upload_to_a_repo
    sign_in alice
    # Only the first file of a session schedules the cleanup, and Redis outlives
    # the rebuilt database that hands out the same ids again
    forget_staging_session
    # Staging schedules Files::CleanupUploadsJob an hour out, through
    # set(wait:).perform_later — the lane's inline Sidekiq would run the
    # cleanup at once. What the request hands over is recorded instead
    scheduled = capture_configured_enqueues(Files::CleanupUploadsJob)
    post '/uploads/stage', params: { file: text_upload, repo_path: repo.path_with_namespace }
    assert_response :created
    body = response.parsed_body
    assert_equal [ 'itest.txt', 'itest upload'.bytesize ], body.values_at('name', 'size')
    attach = AttachFile.find(body['id'])
    assert_equal [ repo.id, alice.id ], [ attach.repo_id, attach.user_id ]
    assert_equal [ [ alice.id, 'Repo', repo.id ] ], scheduled
  ensure
    restore_singleton_method(Files::CleanupUploadsJob, :set)
    forget_staging_session
  end

  def test_stage_upload_rejections
    sign_in alice
    post '/uploads/stage', params: { repo_path: repo.path_with_namespace }
    assert_response :unprocessable_entity, 'no file'

    sign_in outsider
    assert_no_difference -> { AttachFile.count } do
      post '/uploads/stage', params: { file: text_upload, repo_path: repo.path_with_namespace }
    end
    assert_response :unprocessable_entity, 'no push access to the repo'

    sign_out :user
    post '/uploads/stage', params: { file: text_upload, repo_path: repo.path_with_namespace }
    assert_response :redirect, 'anonymous users are sent to log in'
  end

  # ---- Markdown assets ------------------------------------------------------

  def test_markdown_asset_upload_returns_a_public_url
    sign_in alice
    post '/markdown_assets', params: { file: png_upload('itest-asset.png') }
    assert_response :created
    assert_match(/\.png\z/, response.parsed_body['url'])
  end

  def test_markdown_asset_rejections
    sign_in alice
    post '/markdown_assets', params: { file: text_upload }
    assert_response :unprocessable_entity
    assert_equal I18n.t('markdown_assets.invalid_type'), response.parsed_body['error']

    post '/markdown_assets'
    assert_response :unprocessable_entity
    assert_equal I18n.t('markdown_assets.missing_file'), response.parsed_body['error']

    sign_out :user
    post '/markdown_assets', params: { file: png_upload }
    assert_response :redirect
  end

  def test_markdown_asset_type_follows_the_extension
    sign_in alice
    post '/markdown_assets', params: { file: upload_file('<script></script>', filename: 'itest.png', content_type: 'text/html') }
    assert_response :created
    assert_equal 'image/png', Net::HTTP.get_response(URI(response.parsed_body['url']))['content-type']
  end

  def test_markdown_videos_are_the_ones_the_renderer_plays
    videos = Upload::MarkdownMediaService::CONTENT_TYPES.select { |_ext, type| type.start_with?('video/') }.keys
    assert_equal Markdown::Media::EXTENSIONS['video'].map { |ext| ".#{ext}" }.sort, videos.sort
  end

  # ---- /images --------------------------------------------------------------

  def test_images_serves_uploads_sandboxed
    sign_in alice
    post '/markdown_assets', params: { file: upload_file('<svg xmlns="http://www.w3.org/2000/svg"/>', filename: 'itest.svg', content_type: 'image/svg+xml') }
    path = URI(response.parsed_body['url']).path
    sign_out :user

    get "/images#{path}"
    assert_response :success
    assert_equal 'image/svg+xml', response.media_type
    assert_equal 'sandbox', response.headers['Content-Security-Policy']
  end

  def test_images_does_not_serve_other_buckets
    bucket = Gitskiff.config.minio.buckets['attach']
    client = MinioClient.new
    client.ensure_bucket(bucket)
    key = client.upload('itest-private.txt', bucket:, body: 'private')[:id]

    get "/images/#{bucket}/#{key}"
    assert_response :not_found
  end

  # ---- attachments ----------------------------------------------------------

  def test_release_attachment_upload
    sign_in alice
    post '/attachments', params: { file: text_upload('itest-release.txt'), target_type: 'Release',
                                   repo_path: repo.path_with_namespace }
    assert_response :created
    attach = AttachFile.find(response.parsed_body['id'])
    assert_equal [ 'itest-release.txt', 'Release', repo.id ], [ attach.name, attach.attachable_type, attach.repo_id ]
  end

  def test_attachment_rejections
    sign_in alice
    post '/attachments', params: { file: text_upload, target_type: 'Ticket', repo_path: repo.path_with_namespace }
    assert_response :unprocessable_entity, 'unsupported target'

    post '/attachments', params: { file: text_upload, target_type: 'Release', repo_path: 'no/such-repo-itest' }
    assert_response :not_found

    post '/attachments', params: { target_type: 'Release', repo_path: repo.path_with_namespace }
    assert_response :unprocessable_entity, 'no file'

    sign_in outsider
    assert_no_difference -> { AttachFile.count } do
      post '/attachments', params: { file: text_upload, target_type: 'Release', repo_path: repo.path_with_namespace }
    end
    assert_response :forbidden
  end
end
