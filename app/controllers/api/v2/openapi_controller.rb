# frozen_string_literal: true

# GET /api/v2/openapi.json — public, so Swagger UI and client generators can
# fetch it without a token.
class Api::V2::OpenapiController < Api::V2::BaseController
  skip_before_action :authenticate_token!
  skip_before_action :enforce_scope!

  def show
    doc = OpenapiDocument.fetch('v2').merge('servers' => [ { 'url' => "#{request.base_url}/api/v2" } ])
    render json: doc if stale?(etag: doc, public: true)
  end
end
