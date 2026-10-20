# frozen_string_literal: true

# Repository detail and content: tree, file contents, blame, file search,
# refs and latest commits per entry. Ref and path go in the query string.
class Api::V2::ReposController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path
  def show
    summary = Repos::SummaryService.new(@repo, current_user, ref: params[:ref]).call
    render_resource(RepoSummarySerializer::Detail.new(@repo, summary), as: :repo_summary)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/tree?ref=&path=
  def tree
    result = Repos::TreeService.new(@repo, current_user, ref_and_path:).call
    return render_service_error(result) if result.error?

    render_resource(result.payload, as: :repo_tree)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/contents?ref=&path=
  # JSON by default; Accept: application/octet-stream answers the raw bytes.
  def contents
    result = Repos::ContentsService.new(@repo, current_user, ref: params[:ref], path: params[:path], raw: raw_requested?).call
    return render_service_error(result) if result.error?

    blob = result.payload[:blob]
    return render_resource(blob, as: :blob) unless raw_requested?

    send_data blob.data, type: 'application/octet-stream', disposition: 'attachment', filename: blob.name
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/blame?ref=&path=
  def blame
    result = Repos::BlameService.new(@repo, current_user, ref: params[:ref], path: params[:path]).call
    return render_service_error(result) if result.error?

    render_resource(result.payload, as: :repo_blame)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/files/search?ref=&q=
  def files_search
    query = params[:q].to_s.strip
    return validation_failed('q is required', { q: [ 'is missing' ] }) if query.blank?

    result = Repos::FilesSearchService.new(@repo, current_user, ref: params[:ref], q: query).call
    render json: result.payload[:files]
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/refs?type=branches|tags&q=
  def refs
    type = params[:type].presence || 'branches'
    return invalid_enum(:type, Repos::RefsService::TYPES) if Repos::RefsService::TYPES.exclude?(type)

    result = Repos::RefsService.new(@repo, current_user, type:, q: params[:q]).call
    render json: result.payload
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/logs_tree?ref=&path=&offset=
  def logs_tree
    result = Repos::LogsTreeService.new(@repo, current_user, ref_and_path:, offset: params[:offset].to_i).call
    return render_service_error(result) if result.error?

    render_resource(result.payload, as: :repo_logs_tree)
  end

  private

  # The tree services take the Web "ref/path" form and split it on known refs
  def ref_and_path
    [ params[:ref].presence || @repo.default_branch, params[:path].to_s.delete_prefix('/').presence ].compact.join('/')
  end

  def raw_requested?
    request.accept.to_s.include?('application/octet-stream')
  end

  def render_service_error(result)
    render_error(result.message, result.http_status || :unprocessable_entity)
  end
end
