# frozen_string_literal: true

# Tag names may contain slashes, so a single tag is addressed by the `name`
# query parameter (/tag?name=). Deleting tags stays Web-only.
class Api::V2::Repos::TagsController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'
  requires_scope 'repo:write', only: %i[create update]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/tags?q=
  def index
    tags = Repos::Tags::ListService.new(@repo, current_user, search: params[:q].to_s.strip.presence).call.payload[:tags]
    page = paginate(tags)
    render_resource(page.map { |t| TagSerializer::Row.from(t, @repo) }, as: :tag)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/tag?name=
  def show
    name = required_name or return
    tag = @repo.repository.find_tag(name)
    return not_found unless tag

    render_tag(tag)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/tags  { name, ref, message }
  def create
    return unless authorize_repo!(:push_code)

    name = params[:name].to_s.strip
    return validation_failed('name is required', { name: [ 'is missing' ] }) if name.blank?

    result = Repos::Tags::CreateService.new(@repo, current_user).call(
      tag_name: name, target: params[:ref].to_s.strip.presence || @repo.default_branch, message: params[:message]
    )
    return render_legacy_error(result) unless result[:status] == :success

    render_tag(result[:tag], location: api_v2_repo_tag_url(params[:namespace_path], params[:repo_path], name:))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/tag?name=  { message }
  def update
    name = required_name or return
    return unless authorize_repo!(:push_code)
    return validation_failed('message is missing', { message: [ 'is missing' ] }) unless params.key?(:message)

    result = Repos::Tags::UpdateService.new(@repo, current_user).call(tag_name: name, message: params[:message])
    return render_legacy_error(result) unless result[:status] == :success

    render_tag(result[:tag])
  end

  private

  def required_name
    name = params[:name].to_s.strip
    return name if name.present?

    validation_failed('name is required', { name: [ 'is missing' ] })
    nil
  end

  def render_tag(tag, location: nil)
    row = TagSerializer::Row.from(tag, @repo)
    location ? render_created(row, as: :tag, location:) : render_resource(row, as: :tag)
  end

  # The tag services return { status: :error, message:, http_status: }
  def render_legacy_error(result)
    status = result[:http_status] || 422
    status == 422 ? validation_failed(result[:message]) : render_error(result[:message], status)
  end
end
