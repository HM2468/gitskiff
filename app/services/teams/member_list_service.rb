# frozen_string_literal: true

module Teams
  # Team member directory: filtered/paginated member list, the flyout menu's
  # overview (status and role counts, #overview — read on every page of the
  # team through FlyoutMenus) and the current user's member management
  # permissions.
  class MemberListService < Service::TeamBase
    include Pageable

    STATUSES   = %w[active blocked].freeze
    # Owner, manager and maintainer first, then everyone else by join date.
    ROLE_ORDER = Arel.sql(
      "CASE team_roles.ident WHEN 'owner' THEN 0 WHEN 'manager' THEN 1 WHEN 'maintainer' THEN 2 ELSE 3 END"
    )

    def call
      members = filtered_members.page(page).per(per_page)
      success(payload: {
        members:,
        last_active: last_active(members),
        permissions:,
        assignable_roles:
      })
    end

    # Status and role counts of the team's members, for the Members tile's menu
    # (team_members/overview)
    def overview
      role_counts = base_scope.group(:role_id).count
      {
        total:   role_counts.values.sum,
        active:  base_scope.where(active: true).count,
        blocked: base_scope.where(active: false).count,
        roles:   team.available_roles.ladder_order.map { |role| { role:, count: role_counts[role.id].to_i } }
      }
    end

    # Roles the current user may grant. Owner is never assignable here (it
    # follows team ownership); only the owner / super admins can grant manager.
    def assignable_roles
      roles = team.available_roles.where.not(ident: TeamRole::OWNER).ladder_order
      roles = roles.where.not(ident: TeamRole::MANAGER) unless grants_manager?
      roles
    end

    private

    def base_scope
      team.all_team_members.joins(:team_role)
    end

    def filtered_members
      scope = base_scope.includes(:user, :team_role).order(ROLE_ORDER, created_at: :asc)
      scope = scope.where(role_id: params[:role]) if params[:role].present?
      scope = scope.where(active: params[:status] == 'active') if STATUSES.include?(params[:status])
      query = params[:q].to_s.strip.downcase
      if query.present?
        scope = scope.joins(:user).where(
          'LOWER(users.username) LIKE :q OR LOWER(users.name) LIKE :q OR LOWER(team_members.remark) LIKE :q',
          q: "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
        )
      end
      scope
    end

    # Latest repo access per member on this page, across the team's repos.
    def last_active(members)
      AccessLog.where(repo_id: team.team_repo_ids, user_id: members.map(&:user_id))
               .group(:user_id).maximum(:created_at)
    end

    def permissions
      @permissions ||= {
        add:         can?(current_user, :add_member_member, team),
        change_role: can?(current_user, :change_role_member, team),
        setting:     can?(current_user, :setting_member, team),
        destroy:     can?(current_user, :destroy_member, team)
      }
    end

    def grants_manager?
      current_user.super_admin? || current_user.id == team.owner_id
    end
  end
end
