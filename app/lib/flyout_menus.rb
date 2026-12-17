# frozen_string_literal: true

# The data of the layout menus the icon rail opens on hover. Every tile's
# menu (shared/*_flyout_menu) is rendered on every page of its namespace —
# the pointer reads another tile's menu without leaving the page — so a page
# that is not a menu's own still needs that menu's counts. One instance
# serves a request (ApplicationController#flyout_menus) and loads each set
# once; the pages that show the same counts themselves read them from here.
class FlyoutMenus
  def initialize(user, team = nil, params = {})
    @user = user
    @team = team
    @params = params
  end

  # The Repositories tile: { total:, public:, private:, archived } of the team
  # repositories the viewer reads (Repos::OverviewService); nil outside a
  # team, or for a viewer who holds no team role
  def repo_counts
    return unless @team

    @repo_counts ||= Repos::OverviewService.new(Repos::ListService.new(@user, @team).base_scope).counts
  rescue TeamPolicy::Scope::ScopeError
    nil
  end

  # The Members tile: status and role counts (Teams::MemberListService#overview);
  # nil outside a team
  def member_overview
    return unless @team

    @member_overview ||= Teams::MemberListService.new(@team, @user).overview
  end

  # The inbox behind the Notifications tile's menu: the viewer's threads under
  # the request's own filter, unread and repository parameters — on the inbox
  # page its rows are the selected ones
  def inbox
    @inbox ||= EventBus::InboxService.new(@user, filter: @params[:filter], unread: @params[:unread], repo: @params[:repo])
  end

  # The tags of the API v2 document, in order: the API Docs tile's rows
  def api_doc_tags
    @api_doc_tags ||= OpenapiDocument.fetch('v2')['tags'].map { |tag| tag['name'] }
  end

  # The Workspaces tile's rows — the header's namespace switcher lists the same
  # (NamespacesController#index): the viewer's own namespace first, then the
  # teams they may open, most recently updated first
  def workspaces
    @workspaces ||= [ @user ] + @user.accessible_teams.order(updated_at: :desc).to_a
  end
end
