# frozen_string_literal: true

# Instance helpers shared by Alba resources (`include SerializerHelpers`).
# Absolute URLs need `params[:base_url]`, which Api::V2::BaseController passes;
# without it (Web callers) the site-relative path is returned.
module SerializerHelpers
  def html_url(path)
    "#{params[:base_url]}#{path}"
  end

  def repo_html_url(repo, suffix = nil)
    html_url("/#{repo.path_with_namespace}#{suffix}")
  end
end
