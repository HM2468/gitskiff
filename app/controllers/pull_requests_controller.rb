# frozen_string_literal: true

class PullRequestsController < ApplicationController
  before_action :authenticate_user!

  # GET /pull_requests
  def index
    pr_base  = current_user.cared_pull_requests.not_internal_repo
    service  = FilterContext.new(pr_base, { scope: 'all' }, 'pull_request')
    service.need_count = true
    prs = service.execute.distinct.reorder('pull_requests.updated_at desc').page(page_param).per(per_page_param)
    render json: {
      items:        PullRequestSerializer.new(prs).as_json.map(&:deep_stringify_keys),
      open_count:   service.open_count.to_i,
      merged_count: service.merged_count.to_i,
      closed_count: service.close_count.to_i
    }
  end
end
