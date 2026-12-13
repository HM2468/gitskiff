# frozen_string_literal: true

module Teams
  # Hands the team to another active member: the new owner gets the Owner
  # role, the previous one stays on as Manager. The team namespace's owner
  # moves too, so namespace-level mail (e.g. system.team_destroyed) reaches
  # the current owner.
  class TransferService < Service::Base
    attr_reader :team, :new_owner

    def initialize(team, current_user, new_owner)
      @team         = team
      @current_user = current_user
      @new_owner    = new_owner
    end

    def call
      team.with_lock do
        unless team.danger_zone_allowed?(current_user)
          next error(I18n.t('teams.settings.danger.forbidden'), http_status: 403)
        end

        member = new_owner && team.all_team_members.lock.find_by(user_id: new_owner.id)
        if member.nil? || !member.active? || !new_owner.active? || new_owner.id == team.owner_id
          next error(I18n.t('teams.settings.danger.transfer_invalid_target'))
        end

        previous_owner_id = team.owner_id
        team.update_columns(owner_id: new_owner.id, updated_at: Time.current)
        team.namespace&.update_columns(owner_id: new_owner.id, updated_at: Time.current)
        member.update!(role_id: TeamRole.system(TeamRole::OWNER).id)
        team.all_team_members.find_by(user_id: previous_owner_id)
            &.update!(role_id: TeamRole.system(TeamRole::MANAGER).id)
        success
      end
    end
  end
end
