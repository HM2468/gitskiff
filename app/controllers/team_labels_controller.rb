# frozen_string_literal: true

class TeamLabelsController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_admin!
  before_action { @sidebar_tab = 'settings' }

  def index
    @sub    = 'labels'
    @labels = @team.labels.order(:name)
  end

  def create
    label = @team.labels.new(label_params)
    if label.save
      redirect_to team_labels_path(team_path), notice: t('teams.settings.labels.created')
    else
      redirect_to team_labels_path(team_path), alert: label.errors.full_messages.to_sentence
    end
  end

  def update
    label = @team.labels.find(params[:id])
    if label.update(label_params)
      redirect_to team_labels_path(team_path), notice: t('teams.settings.labels.updated')
    else
      redirect_to team_labels_path(team_path), alert: label.errors.full_messages.to_sentence
    end
  end

  def destroy
    label = @team.labels.find(params[:id])
    label.updated_by_id = current_user.id
    label.destroy
    redirect_to team_labels_path(team_path), notice: t('teams.settings.labels.deleted')
  end

  private

  def label_params
    attrs = params.require(:label).permit(:name, :color, :description)
    # color_field inputs submit "#rrggbb"; labels store the bare 6-digit hex
    attrs[:color] = attrs[:color].to_s.delete_prefix('#') if attrs[:color].present?
    attrs
  end

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_admin!
    member = @team.member(current_user)
    return if member&.active? && TeamRole::ADMIN_IDENTS.include?(member.team_role&.ident)
    return if current_user&.super_admin?

    render_403
  end

  def team_path
    @team.complete_path.presence || @team.path
  end
end
