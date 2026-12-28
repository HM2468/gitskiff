# frozen_string_literal: true

# POST /api/v1/hooks/cicd/runs/:id — the callback an external CI sends for
# one trigger (docs/design/cicd_design.md 8). :id is the main run; the per-trigger
# callback token (Authorization: Bearer) authenticates it and stops working
# once the main run is terminal. Every callback of a known run is logged in
# cicd_integration_events (direction in, body redacted, never the token).
class Api::V1::Hooks::CicdRunsController < Api::V1::Hooks::BaseController
  # Callbacks per main run and minute; a pipeline with 50 checks reporting
  # start and end stays far below it
  RATE_LIMIT = 300

  def create
    run = Checks::Run.pipelines.find_by(id: request.path_parameters[:id].to_s[Gitskiff::Regex::ONLY_DIGITS])
    return not_found unless run&.integration && run.callback_token_matches?(bearer_token)
    return render_error('Too many callbacks for this run', :too_many_requests) if rate_limited?(run)

    body = raw_body or return
    payload = Cicd::CallbackPayload.new(body)
    unless payload.valid?
      log!(run, body, 'failed', status: 422, errors: payload.errors)
      return validation_failed('The callback is invalid', payload.errors)
    end

    result = Cicd::RunTransitions.apply_callback!(run, payload)
    return not_found unless result

    applied = result[:run] != 'ignored' || result[:checks].values.any? { |value| value != 'ignored' }
    log!(run, body, applied ? 'processed' : 'ignored', status: 200, **result)
    render json: { applied:, **result }
  end

  private

  def rate_limited?(run)
    key = "cicd:callbacks:#{run.id}:#{Time.current.to_i / 60}"
    count = Rails.cache.increment(key, 1, expires_in: 2.minutes)
    count.to_i > RATE_LIMIT
  end

  def log!(run, body, state, **result)
    request_body = begin
      JSON.parse(body)
    rescue JSON::ParserError
      { 'unparsed' => body.first(1024) }
    end
    request_body = { 'body' => request_body } unless request_body.is_a?(Hash)
    run.integration.integration_events.create!(
      repo_id: run.repo_id, direction: 'in', state:, processed_at: Time.current, attempts: 1,
      request: request_body.merge('run_id' => run.id), result: result.deep_stringify_keys
    )
  end
end
