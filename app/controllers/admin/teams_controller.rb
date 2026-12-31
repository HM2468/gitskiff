# frozen_string_literal: true

module Admin
  class TeamsController < BaseController
    panel :teams
    before_action { render_404 unless current_user.team_admin? }

    def index
      @teams = Team.includes(:owner).order(:name, :id)
                   .page(page_param).per(per_page_param(default: PAGE_SIZE_LG))
    end

    def update_owner
      team = Team.find_by(id: params[:id])
      return render_404 unless team

      new_owner = User.find_by(id: params.expect(:owner_id))
      # Rooted: Admin::Teams (the nested controllers) would shadow Teams here
      result = ::Teams::TransferService.new(team, current_user, new_owner, administrative: true).call
      return redirect_to(admin_teams_path(page: page_param), alert: result.message, status: :see_other) unless result.success?

      Gitskiff::DangerOperationLogger.info(
        "Admin teams: user #{current_user.id} transferred team #{team.id} to user #{new_owner.id}"
      )
      redirect_to admin_teams_path(page: page_param), status: :see_other,
                  notice: t('teams.settings.danger.transfer_success', name: new_owner.username)
    end
  end
end
