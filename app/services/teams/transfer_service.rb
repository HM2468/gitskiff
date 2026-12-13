# frozen_string_literal: true

module Teams
  # Admin transfers can also add the recipient to the team. The new owner gets
  # the Owner role, and the previous one stays on as Manager. The namespace owner
  # moves too, so namespace-level mail (e.g. system.team_destroyed) reaches
  # the current owner.
  class TransferService < Service::Base
    attr_reader :team, :new_owner

    def initialize(team, current_user, new_owner, administrative: false)
      @team         = team
      @current_user = current_user
      @new_owner    = new_owner
      @administrative = administrative
    end

    def call
      team.with_lock do
        allowed = @administrative ? current_user&.team_admin? : team.danger_zone_allowed?(current_user)
        unless allowed
          next error(I18n.t('teams.settings.danger.forbidden'), http_status: 403)
        end

        recipient = User.active.lock.find_by(id: new_owner.id) if new_owner
        member = team.all_team_members.lock.find_by(user_id: recipient.id) if recipient
        unless recipient && recipient.id != team.owner_id && (@administrative || member&.active?)
          key = @administrative ? 'admin.teams.invalid_owner' : 'teams.settings.danger.transfer_invalid_target'
          next error(I18n.t(key))
        end

        previous_owner_id = team.owner_id
        member ||= team.all_team_members.build(user: recipient)
        member.assign_attributes(active: true, block_status: nil, block_message: nil) if @administrative
        member.update!(role_id: TeamRole.system(TeamRole::OWNER).id)
        team.update_columns(owner_id: recipient.id, updated_at: Time.current)
        team.namespace&.update_columns(owner_id: recipient.id, updated_at: Time.current)
        team.all_team_members.find_by(user_id: previous_owner_id)
            &.update!(role_id: TeamRole.system(TeamRole::MANAGER).id)
        success
      end
    end
  end
end
