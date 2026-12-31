# frozen_string_literal: true

module Admin
  module Teams
    # A team's avatar, replaced from the admin team list
    class AvatarsController < Admin::BaseController
      panel :teams
      before_action { render_404 unless current_user.team_admin? }

      def update
        team = Team.find_by(id: params[:team_id])
        return render_404 unless team

        if params[:file].present? && team.upload_avatar(params[:file])
          redirect_to admin_teams_path(page: page_param), status: :see_other,
                      notice: t('admin.teams.avatar_updated', name: team.name)
        else
          # A refused file says why (Avatarizable); anything else is the generic failure
          redirect_to admin_teams_path(page: page_param), status: :see_other,
                      alert: team.errors.full_messages_for(:avatar).first || t('teams.settings.avatar_failed')
        end
      end
    end
  end
end
