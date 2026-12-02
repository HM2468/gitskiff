# frozen_string_literal: true

# Landing paths for team settings scopes (Team::SETTING_SCOPES).
module TeamSettingsHelper
  def team_setting_scope_path(team, scope)
    team_path = team.complete_path.presence || team.path
    case scope.to_sym
    when :general         then team_settings_path(team_path)
    when :role            then team_role_list_path(team_path)
    when :ticket_priority then team_ticket_priority_list_path(team_path)
    when :ticket_state    then team_ticket_state_list_path(team_path)
    when :ticket_type     then team_ticket_type_list_path(team_path)
    when :label           then team_labels_path(team_path)
    when :template        then team_template_list_path(team_path)
    when :webhook         then team_settings_web_hooks_path(team_path)
    when :cicd            then team_cicd_path(team_path)
    end
  end

  # System roles are stored with English names; show the translated ones.
  def team_role_display_name(role)
    return role.name unless role.system_default

    t("teams.settings.roles.builtin.#{role.ident}.name", default: role.name)
  end

  def team_role_display_description(role)
    return role.description unless role.system_default

    t("teams.settings.roles.builtin.#{role.ident}.description", default: role.description.to_s)
  end

  # The repository role a team role maps to (TeamRole#repo_access_level → a
  # RepoMember level name), nil without repository access. The team owner owns
  # every team repository, so the owner role maps to Owner rather than to the
  # Admin its bits alone derive.
  def team_role_repo_level(role)
    return RepoMember::OWNER if role.ident == TeamRole::OWNER

    role.repo_access_level
  end

  def team_role_repo_level_name(role)
    level = team_role_repo_level(role)
    return team_role_repo_level_label(role) if level.zero?

    t('teams.settings.roles.repo_role', role: team_role_repo_level_label(role))
  end

  # Only the name of the repository role a team role maps to; a role without
  # repository access reads "no access to repositories".
  def team_role_repo_level_label(role)
    level = team_role_repo_level(role)
    return t('teams.settings.roles.repo_role_none') if level.zero?

    t("repos.settings.members.access_levels.#{RepoMember.access_levels.key(level)}")
  end

  # Team template settings: ticket templates are addressed by ticket type,
  # the other kinds by name.
  def team_template_edit_target_path(team_ns, kind, ticket_type = nil)
    ticket_type ? team_ticket_template_edit_path(team_ns, ticket_type.id) : team_template_edit_path(team_ns, kind)
  end

  def team_template_update_target_path(team_ns, kind, ticket_type = nil)
    ticket_type ? team_ticket_template_update_path(team_ns, ticket_type.id) : team_template_update_path(team_ns, kind)
  end

  def team_template_reset_target_path(team_ns, kind, ticket_type = nil)
    ticket_type ? team_ticket_template_reset_path(team_ns, ticket_type.id) : team_template_reset_path(team_ns, kind)
  end

  def team_template_title(kind, ticket_type = nil)
    return t('teams.settings.templates.kinds.ticket', name: ticket_type.display_name) if ticket_type

    t("teams.settings.templates.kinds.#{kind}")
  end
end
