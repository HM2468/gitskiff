# frozen_string_literal: true

# The icon rail of the team and user shells (shared/namespace_sidebar) and
# the flyout menu that opens from it (shared/*_flyout_menu) read one list of
# tiles, so the menu holds exactly one layout menu per tile, under the tile's
# wording.
module NamespaceShellHelper
  # A namespace's tiles, top to bottom: { tab: (the key of the tile and of its
  # menu), tabs: (the keys of the lists one tile groups), icon:, label:, url: }.
  # The settings tile of a team is there for whom the team is manageable.
  def namespace_rail_items(kind, namespace_path, team: current_team, user: current_user)
    case kind
    when 'team'
      [
        { tab: 'home',           icon: :home_fill,     label: t('common.namespace_sidebar.team.home'),          url: team_home_path(namespace_path) },
        { tab: 'repos',          icon: :repos,         label: t('common.namespace_sidebar.team.repos'),          url: team_home_repos_path(namespace_path) },
        { tab: 'tickets',        icon: :ticket,        label: t('common.namespace_sidebar.team.tickets'),        url: team_home_tickets_path(namespace_path) },
        { tab: 'sprints',        icon: :sprint_agile,  label: t('common.namespace_sidebar.team.sprints'),        url: team_home_sprints_path(namespace_path) },
        { tab: 'knowledge_base', icon: :wiki_fill,     label: t('common.namespace_sidebar.team.knowledge_base'), url: team_home_knowledge_base_path(namespace_path) },
        { tab: 'members',        icon: :teams,         label: t('common.namespace_sidebar.team.members'),        url: team_home_members_path(namespace_path) },
        ({ tab: 'settings',      icon: :settings_fill, label: t('common.namespace_sidebar.team.settings'),
           url: team_home_settings_path(namespace_path) } if team&.manageable_by?(user))
      ].compact
    when 'user'
      [
        { tab: 'workspaces', icon: :workspaces, label: t('layouts.header.workspaces'), url: user_workspaces_path(namespace_path) },
        { tab: 'notifications', icon: :notification, label: t('common.namespace_sidebar.user.notifications'), url: user_inbox_path(namespace_path) },
        # One tile for the repository, pull request and ticket lists
        # (UserResources); it opens the first of them, the repositories
        { tab: 'resources', tabs: UserResources::TABS, icon: :resources,
          label: t('common.namespace_sidebar.user.resources'), url: user_home_repos_path(namespace_path) },
        { tab: 'api_docs', icon: :api_docs, label: t('common.namespace_sidebar.user.api_docs'), url: api_docs_path },
        { tab: 'manual',   icon: :manual,  label: t('common.namespace_sidebar.user.manual'),   url: manual_path },
        { tab: 'settings', icon: :settings_fill, label: t('common.namespace_sidebar.user.settings'), url: user_home_settings_path(namespace_path) }
      ]
    else
      []
    end
  end

  # Whether a page's tab selects a tile: the tile keyed by it, or the one
  # that groups the tab's list among its tabs
  def namespace_rail_tile_selected?(item, tab)
    item[:tab] == tab || Array(item[:tabs]).include?(tab)
  end

  # The key of the tile a page's tab selects; the first tile's for a blank or
  # unknown tab
  def namespace_rail_active_tab(items, tab)
    (items.find { |item| namespace_rail_tile_selected?(item, tab) } || items.first)&.fetch(:tab)
  end
end
