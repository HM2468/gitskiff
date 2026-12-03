# frozen_string_literal: true

# Team role settings. Builtin roles are shared read-only rows (team_id NULL)
# shown with every team; only custom roles can be created, edited and deleted.
class TeamRolesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_role!
  before_action { @sidebar_tab = 'settings'; @sub = 'roles' }
  before_action :find_role, only: %i[edit update destroy]
  before_action :reject_system_role!, only: %i[update destroy]

  def index
    @roles         = @team.available_roles.ladder_order
    @member_counts = @team.all_team_members.group(:role_id).count
  end

  def new
    @role = @team.team_roles.new
  end

  def create
    @role = @team.team_roles.new(role_params.merge(ident: TeamRole::DEFAULT_IDENT, system_default: false))
    assign_permissions(@role)
    if @role.save
      redirect_to team_role_list_path(team_path), notice: t('teams.settings.roles.created')
    else
      flash.now[:alert] = @role.errors.full_messages.to_sentence
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    @role.assign_attributes(role_params)
    assign_permissions(@role)
    if @role.save
      redirect_to team_role_list_path(team_path), notice: t('teams.settings.roles.updated')
    else
      flash.now[:alert] = @role.errors.full_messages.to_sentence
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    error = if @role.id == @team.default_role_id
              t('teams.settings.roles.default_role_error')
            elsif @team.all_team_members.exists?(role_id: @role.id)
              t('teams.settings.roles.in_use_error')
            end
    return redirect_to(team_role_list_path(team_path), alert: error) if error

    if @role.destroy
      redirect_to team_role_list_path(team_path), notice: t('teams.settings.roles.deleted')
    else
      redirect_to team_role_list_path(team_path), alert: @role.errors.full_messages.to_sentence
    end
  end

  private

  # The repository role is a plain attribute: the form's dropdown posts
  # team_role[repo_access_level], one of TeamRole::REPO_LEVELS
  def role_params
    params.require(:team_role).permit(:name, :description, :repo_access_level)
  end

  # Content bits from the checkbox matrix
  def assign_permissions(role)
    role.permissions_1, role.permissions_2 = TeamRole.permissions_from_actions(permission_params)
  end

  # Nested checkbox groups: permissions[section][resource][] = action
  def permission_params
    raw = params[:permissions]
    raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : {}
  end

  def find_role
    @role = @team.available_roles.find_by(id: params[:id])
    render_404 unless @role
  end

  def reject_system_role!
    return unless @role.system_default

    redirect_to team_role_list_path(team_path), alert: t('teams.settings.roles.readonly_hint')
  end

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    return render_404 unless @team

    @team_ns = team_path
  end

  def authorize_team_role!
    render_403 unless @team.setting_scope_allowed?(current_user, :role)
  end

  def team_path
    @team.complete_path.presence || @team.path
  end
end
