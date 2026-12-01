# frozen_string_literal: true

# Loads @pull_request from /namespaces/:namespace_path/repos/:repo_path/pulls/:iid (after
# Api::V2::RepoScoped has loaded @repo). Unknown iids and pull requests the
# user cannot read answer 404, same read rule as the Web PR page.
module Api::V2::PullRequests::Scoped
  extend ActiveSupport::Concern

  private

  def load_pull_request
    iid = params[:iid].to_s
    @pull_request = @repo.pull_requests.find_by(iid:) if iid.match?(Gitskiff::Regex::ONLY_DIGITS)
    not_found unless @pull_request && can?(current_user, :read, @pull_request)
  end
end
