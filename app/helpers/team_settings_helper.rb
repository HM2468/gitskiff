# frozen_string_literal: true

# Landing paths for team settings scopes (Team::SETTING_SCOPES).
module TeamSettingsHelper
  def team_setting_scope_path(team, scope)
    team_path = team.complete_path.presence || team.path
    case scope.to_sym
    when :general         then team_settings_path(team_path)
    when :initial_branch  then team_initial_branch_settings_path(team_path)
    # Roles page is not built yet; it lands on the general page for now.
    when :role            then team_settings_path(team_path)
    when :ticket_priority then team_ticket_priority_list_path(team_path)
    when :ticket_state    then team_ticket_state_list_path(team_path)
    when :ticket_type     then team_ticket_type_list_path(team_path)
    when :label           then team_labels_path(team_path)
    end
  end
end
