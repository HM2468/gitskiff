# frozen_string_literal: true

class TeamMembersController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'members' }
  before_action -> { require_member_permission!(:add_member_member) }, only: %i[candidates create]
  before_action -> { require_member_permission!(:change_role_member) }, only: :update_role
  before_action -> { require_member_permission!(:setting_member) }, only: %i[update_remark block activate]
  before_action -> { require_member_permission!(:destroy_member) }, only: :destroy
  before_action :find_member, only: %i[update_role update_remark block activate destroy]
  before_action :protect_member!, only: %i[update_role block destroy]

  def index
    service = Teams::MemberListService.new(@team, current_user, params.permit(:q, :role, :status, :page).to_h.merge(per_page: PAGE_SIZE_ML))
    payload = service.call.payload
    @members          = payload[:members]
    @last_active      = payload[:last_active]
    @member_overview  = payload[:overview]
    @permissions      = payload[:permissions]
    @assignable_roles = payload[:assignable_roles]
  end

  # GET /:namespace/dashboard/members/candidates — active users not yet in the team.
  def candidates
    users = User.active.select(:id, :name, :username, :avatar)
                .where.not(id: @team.all_team_members.select(:user_id))
    query = params[:q].to_s.strip.downcase
    users = users.where('LOWER(username) LIKE :q OR LOWER(name) LIKE :q', q: "%#{query}%") if query.present?
    users = users.order(Arel.sql('LOWER(username) ASC')).page(page_param).per(per_page_param)

    render json: { items: users.map { |user| lean_user(user) }, total: users.total_count }
  end

  def create
    role     = assignable_roles.find_by(id: params[:role_id])
    user_ids = params[:user_ids].to_s.split(',').map(&:to_i).reject(&:zero?)
    return redirect_back_to_members(alert: t('teams.members.flash.invalid')) if role.nil? || user_ids.empty?

    added = 0
    User.active.where(id: user_ids).where.not(id: @team.all_team_members.select(:user_id)).find_each do |user|
      @team.all_team_members.create!(user_id: user.id, role_id: role.id, active: true,
                                     remark: user.name.presence || user.username)
      EventBus.publish('team.member_added', actor: current_user, subject: @team, team: @team,
                                            metadata: { member_user_id: user.id, action: 'add' })
      added += 1
    end
    redirect_back_to_members(notice: t('teams.members.flash.added', count: added))
  end

  def update_role
    role = assignable_roles.find_by(id: params[:role_id])
    return redirect_back_to_members(alert: t('teams.members.flash.invalid')) unless role

    @member.update_by = current_user
    @member.update!(role_id: role.id)
    redirect_back_to_members(notice: t('teams.members.flash.role_changed', name: member_name, role: role.name))
  end

  def update_remark
    remark = params[:remark].to_s.strip
    if remark.blank?
      @member.update_column(:remark, nil)
    elsif !@member.update(remark:)
      return redirect_back_to_members(alert: @member.errors.full_messages.to_sentence)
    end
    redirect_back_to_members(notice: t('teams.members.flash.remark_updated', name: member_name))
  end

  def block
    @member.block!(current_user)
    redirect_back_to_members(notice: t('teams.members.flash.blocked', name: member_name))
  end

  def activate
    @member.activate!(current_user)
    redirect_back_to_members(notice: t('teams.members.flash.activated', name: member_name))
  end

  def destroy
    name = member_name
    if Teams::MemberService.move_user_outside_team(@member.user, current_user, @team)
      redirect_back_to_members(notice: t('teams.members.flash.removed', name:))
    else
      redirect_back_to_members(alert: t('teams.members.flash.failed'))
    end
  end

  private

  def require_member_permission!(action)
    render_403 unless current_user.can?(action, @team)
  end

  def find_member
    @member = @team.all_team_members.includes(:user, :team_role).find_by(id: params[:id])
    render_404 unless @member
  end

  # The owner and the acting user themselves are never role-changed, blocked or removed here.
  def protect_member!
    return unless @member.user_id == @team.owner_id || @member.user_id == current_user.id

    redirect_back_to_members(alert: t('teams.members.flash.protected'))
  end

  def assignable_roles
    Teams::MemberListService.new(@team, current_user).assignable_roles
  end

  def member_name
    @member.user&.name.presence || @member.user&.username
  end

  def lean_user(user)
    display_name = user.name.presence || user.username
    { id: user.id, name: display_name, avatar_url: user.avatar_url,
      avatar_color: helpers.ui_avatar_color(display_name) }
  end

  def redirect_back_to_members(flash_options)
    redirect_back_or_to team_dashboard_members_path(params[:namespace]), **flash_options
  end
end
