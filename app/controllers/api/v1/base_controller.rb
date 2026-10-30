# frozen_string_literal: true

# Base for API v1, the machine API: callers are Gitskiff's own services
# (/api/v1/internal/*) and, later, external systems a team configures (CI
# reporting, inbound webhooks). Each area authenticates with its own machine
# credential; v1 never accepts personal access tokens, OAuth tokens or a
# session. The public API for users and integrations is v2 (Api::BaseController).
class Api::V1::BaseController < ActionController::API
  before_action { I18n.locale = :en }
end
