# frozen_string_literal: true

class InsightsController < RepoResourceController
  # GET /:namespace/:repo_path/insights
  def show
    @insights = Repos::InsightsService.new(@repo, current_user).call
  end
end
