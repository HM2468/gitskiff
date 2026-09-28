# frozen_string_literal: true

# Catch-all for unknown /api/v2 paths (including removed routes): answers the
# standard JSON 404 instead of the Rails HTML error page. No token needed, so
# a typo never reads as an auth problem.
class Api::V2::RoutingErrorsController < Api::V2::BaseController
  skip_before_action :authenticate_token!
  skip_before_action :enforce_scope!

  def show
    not_found
  end
end
