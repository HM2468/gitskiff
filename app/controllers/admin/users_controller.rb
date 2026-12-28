# frozen_string_literal: true

module Admin
  # Every account on the instance. Users admins create accounts here (the only
  # way in when self sign-up is off), edit them, block and remove them; only
  # super admins assign roles and manage other super admins, so the panel bit
  # cannot be used to escalate. Removal is the soft remove (Users::DestroyJob
  # anonymizes the account and keeps its tickets, pull requests and comments).
  class UsersController < BaseController
    panel :users

    STATES = %w[active blocked].freeze
    ROLES  = %w[super_admin team_creator].concat(User::ADMIN_PANELS.keys.map(&:to_s)).freeze

    before_action :set_user, only: %i[edit update block activate destroy]
    before_action :protect_super_admin, only: %i[edit update block activate destroy]
    before_action :protect_self, only: %i[block destroy]

    def index
      @state = params[:state].presence_in(STATES)
      @role  = params[:role].presence_in(ROLES)
      @q     = params[:q].to_s.strip
      @users = filtered_users.order(created_at: :desc)
                             .page(page_param).per(per_page_param(default: PAGE_SIZE_LG))
    end

    def new
      @user = User.new
    end

    def create
      @user = User.new(user_params.slice(:username, :name, :email, :password))
      @user.name = @user.username if @user.name.blank?
      @user.password_confirmation = @user.password
      @user.need_change_password  = true
      @user.assign_admin_roles(**role_params) if current_user.super_admin?
      @user.skip_confirmation!

      if @user.save
        redirect_to admin_users_path, notice: t('admin.users.flash.created', name: @user.username)
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
    end

    def update
      attrs = user_params.slice(:username, :name)
      # Own password and roles are changed elsewhere (profile settings) or by
      # another super admin, so nobody demotes or signs out themselves here
      unless @user == current_user
        if (password = user_params[:password]).present?
          attrs.merge!(password:, password_confirmation: password, need_change_password: true)
        end
        @user.assign_admin_roles(**role_params) if current_user.super_admin?
      end
      @user.assign_attributes(attrs)

      if @user.save
        redirect_to admin_users_path, notice: t('admin.users.flash.updated', name: @user.username)
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def block
      # block! returns false without a word on a state that cannot be blocked
      # (blocked or removed already)
      unless @user.may_block?
        return redirect_back_or_to admin_users_path, alert: t('admin.users.flash.block_failed', name: @user.username)
      end

      @user.block!
      redirect_back_or_to admin_users_path, notice: t('admin.users.flash.blocked', name: @user.username)
    end

    def activate
      unless @user.may_activate?
        return redirect_back_or_to admin_users_path, alert: t('admin.users.flash.activate_failed', name: @user.username)
      end

      @user.activate!
      redirect_back_or_to admin_users_path, notice: t('admin.users.flash.activated', name: @user.username)
    end

    def destroy
      unless @user.removable?
        return redirect_to(admin_users_path, alert: t('admin.users.flash.owns_team', name: @user.username))
      end

      @user.remove!
      redirect_to admin_users_path, notice: t('admin.users.flash.removed', name: @user.username)
    end

    private

    def filtered_users
      users = User.where(state: @state || STATES)
      users = users.where('users.role & :bit = :bit', bit: User::ADMINS[:SUPER_ADMIN]) if @role == 'super_admin'
      users = users.team_creators if @role == 'team_creator'
      if (bit = User::ADMIN_PANELS[@role&.to_sym])
        users = users.where('users.role & :bit = :bit', bit:)
      end
      return users if @q.blank?

      pattern = "%#{User.sanitize_sql_like(@q)}%"
      users.where('users.username ILIKE :p OR users.name ILIKE :p OR users.email ILIKE :p', p: pattern)
    end

    def set_user
      @user = User.where(state: STATES).find_by(id: params[:id]) || render_404
    end

    # A users admin who is not a super admin could otherwise take over a super
    # admin account (password reset) or lock it out
    def protect_super_admin
      return if current_user.super_admin? || !@user.super_admin?

      redirect_to admin_users_path, alert: t('admin.users.flash.super_admin_only', name: @user.username)
    end

    # An admin cannot lock themselves out
    def protect_self
      redirect_to admin_users_path, alert: t('admin.users.flash.self') if @user == current_user
    end

    def user_params
      params.require(:user).permit(:username, :name, :email, :password, :super_admin, :can_create_team,
                                   panels: User::ADMIN_PANELS.keys)
    end

    def role_params
      panels = user_params[:panels].to_h
      {
        super_admin:     user_params[:super_admin] == '1',
        can_create_team: user_params[:can_create_team] == '1',
        panels:          User::ADMIN_PANELS.keys.select { panels[it.to_s] == '1' }
      }
    end
  end
end
