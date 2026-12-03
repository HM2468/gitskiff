# frozen_string_literal: true

# Deleting releases stays Web-only.
class Api::V2::Repos::ReleasesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'
  requires_scope 'repo:write', only: %i[create update]

  WRITE_FIELDS = %i[title description tag_version ref].freeze

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/releases
  def index
    render_collection(@repo.releases.includes(:author, :repo).order(id: :desc), as: :release)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/releases/:id
  def show
    render_detail(find_release)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/releases
  #   { tag_version, title, description, ref, prerelease }
  def create
    return unless authorize_repo!(:push_code)

    attrs = release_attrs
    missing = %i[tag_version title description].select { |k| attrs[k].blank? }
    return validation_failed("#{missing.join(', ')} is required", missing.index_with { [ 'is missing' ] }) if missing.any?

    attrs[:ref] ||= @repo.default_branch
    attrs[:release_type] ||= Release::NOT_PRERELEASE
    result = Releases::CreateService.new(@repo, current_user, { release: attrs }).call
    return render_service_error(result) if result.error?

    release = result.payload[:release]
    render_detail(release, location: api_v2_repo_release_url(params[:namespace_path], params[:repo_path], release.id))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/releases/:id
  #   Repo Maintainer and above, or the release's author with Repo Developer
  #   (RepoPolicy#release_update!, like the Web edit page)
  def update
    release = find_release
    return forbidden unless RepoPolicy.new(current_user, @repo).release_update!(release)

    attrs = release_attrs
    blank = %i[tag_version title description].select { |k| attrs.key?(k) && attrs[k].blank? }
    return validation_failed("#{blank.join(', ')} can't be blank", blank.index_with { [ "can't be blank" ] }) if blank.any?

    # The service resolves the tag from tag_version, so keep the current one
    attrs[:tag_version] ||= release.tag_version
    result = Releases::UpdateService.new(@repo, current_user, { id: release.id, release: attrs }).call
    return render_service_error(result) if result.error?

    render_detail(result.payload[:release])
  end

  private

  def find_release
    @repo.releases.includes(:author, :attach_files, :zip_attach_file, :tar_gz_attach_file).find(params[:id])
  end

  # Only the fields that were sent
  def release_attrs
    attrs = WRITE_FIELDS.select { |k| params.key?(k) }.index_with { |k| params[k].to_s.strip }
    unless params[:prerelease].nil?
      prerelease = ActiveModel::Type::Boolean.new.cast(params[:prerelease])
      attrs[:release_type] = prerelease ? Release::IS_PRERELEASE : Release::NOT_PRERELEASE
    end
    attrs.with_indifferent_access
  end

  def render_detail(release, location: nil)
    opts = { as: :release, with_traits: :detail }
    location ? render_created(release, location:, **opts) : render_resource(release, **opts)
  end
end
