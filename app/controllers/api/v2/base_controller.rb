# frozen_string_literal: true

# Version layer for API v2: serializer resolution and collection rendering.
# Authentication, scopes, errors and pagination live in Api::BaseController so
# later versions inherit them unchanged.
class Api::V2::BaseController < Api::BaseController
  private

  # serialize(pr, as: :pull_request, with_traits: :detail)
  # `context` is merged into the serializer params (e.g. preloaded lookups)
  def serialize(object, as:, context: {}, **opts)
    serializer_for(as).new(object, params: serializer_params.merge(context), **opts)
  end

  # Later versions override this to look up e.g. V3::UserSerializer first
  def serializer_for(name)
    "#{name.to_s.camelize}Serializer".constantize
  end

  def serializer_params
    { current_user:, base_url: request.base_url }
  end

  def render_resource(object, as:, status: :ok, **opts)
    render json: serialize(object, as:, **opts).serialize, status:
  end

  # 201 with the new resource's API URL in the Location header
  def render_created(object, as:, location:, **opts)
    response.headers['Location'] = location
    render_resource(object, as:, status: :created, **opts)
  end

  # Maps a failed ServiceResponse onto the API error body
  def render_service_error(resp)
    status = Rack::Utils.status_code(resp.http_status || :unprocessable_entity)
    status == 422 ? validation_failed(resp.message) : render_error(resp.message, status)
  end

  # Paginates, sets Link / X-Total-Count / X-Total-Pages and renders a plain array
  def render_collection(records, as:, **opts)
    render json: serialize(paginate(records), as:, **opts).serialize
  end

  # 422 for a query param outside its documented enum
  def invalid_enum(name, values)
    validation_failed("#{name} must be one of: #{values.join(', ')}", { name => [ 'is invalid' ] })
  end

  # Plain-array body for data that is already fully built (e.g. git objects)
  def render_page(records)
    render json: paginate(records)
  end
end
