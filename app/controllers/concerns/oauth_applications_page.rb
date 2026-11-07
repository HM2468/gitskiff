# frozen_string_literal: true

# Collection loading shared by the merged applications settings page
# (/ :namespace / settings / applications): managed (owned) OAuth
# applications above, authorized third-party applications below. Both
# AuthorizedApplicationsController (page + grant revoke) and
# OauthApplicationsController (owned app write actions rendering the page)
# include it.
module OauthApplicationsPage
  extend ActiveSupport::Concern

  # One row per authorized application: scopes merged over its tokens, latest use
  Grant = Struct.new(:application, :scopes, :authorized_at, :last_used_at)

  private

  # Applications the user created (first-party confidential clients);
  # dynamically registered agents (RFC 7591) have no owner-managed lifecycle
  # and never appear here. The per-user MCP application lives on the AI
  # agents (MCP) settings page instead.
  def load_managed_applications
    @applications = current_user.oauth_applications.where(dynamically_registered: false, mcp: false).order(created_at: :desc)
  end

  def load_authorized_grants
    tokens = current_user.oauth_access_tokens.authorized.includes(:application).order(:created_at)
    @grants = tokens.group_by(&:application).reject { |application, _| application.mcp? }.map do |application, app_tokens|
      Grant.new(application, app_tokens.flat_map(&:granted_scopes).uniq,
                app_tokens.first.created_at, app_tokens.filter_map(&:last_used_at).max)
    end
    @grants.sort_by! { |grant| -(grant.last_used_at || grant.authorized_at).to_i }
  end
end
