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
end
