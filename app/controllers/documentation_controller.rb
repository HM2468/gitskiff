# frozen_string_literal: true

class DocumentationController < ApplicationController
  before_action :redirect_legacy_path, if: -> { request.path_parameters.key?(:namespace) }

  # Keep the signed-in viewer's navigation without a namespace in the URL.
  def current_namespace_kind = 'user'
  def current_namespace_path = current_user&.username

  # API v2 docs: an overview tab (auth, errors, pagination) plus one
  # Swagger UI tab per OpenAPI tag
  def api_docs
    doc = OpenapiDocument.fetch('v2')
    @api_tags = doc['tags']
    @api_tag = @api_tags.find { |tag| tag['name'].parameterize == params[:tag] }&.fetch('name')
    @api_spec = api_spec_for_tag(doc, @api_tag) if @api_tag
    render 'users/home/api_docs'
  end

  # One page of the user manual (Manual), its landing page by default. The
  # repository roles page takes the repository kind (team, or personal with
  # its issues) and a role to highlight — the links from a repository pass
  # the viewer's own
  def manual
    @manual_page = Manual.find(params[:doc].presence || Manual.default[:key])
    return render_404 unless @manual_page

    @repo_kind = params[:repo] == 'personal' ? 'personal' : 'team'
    @highlight_role = params[:role] if RepoRoleMatrix.columns.any? { |key, _| key == params[:role] }
    render 'users/home/manual'
  end

  private

  def current_team = nil

  def redirect_legacy_path
    path = action_name == 'manual' ? manual_path(doc: request.path_parameters[:doc]) : api_docs_path
    path += "?#{request.query_string}" if request.query_string.present?
    redirect_to path, status: :moved_permanently
  end

  # Keeps only the operations of one tag; components stay whole so every $ref resolves
  def api_spec_for_tag(doc, tag)
    paths = doc['paths'].filter_map do |path, item|
      ops = item.select { |_, op| op.is_a?(Hash) && op['tags']&.include?(tag) }
      [ path, ops ] if ops.any?
    end
    doc.merge('paths' => paths.to_h,
              'tags' => doc['tags'].filter_map { |entry| entry.except('description') if entry['name'] == tag },
              'servers' => [ { 'url' => "#{request.base_url}/api/v2" } ])
  end
end
