# frozen_string_literal: true

module Teams
  # Returns a paginated list of users, repos, or groups for autocomplete dropdowns.
  #
  # Usage:
  #   result = Teams::ListService.new(current_user, team, params).call
  #   result.success?
  #   result.payload[:data]
  class ListService < Service::Base
    include Pageable

    VALID_TYPES = %w[user repo group].freeze

    def initialize(current_user, team = nil, params = {})
      @current_user = current_user
      @team         = team
      @params       = params
    end

    def call
      type = @params[:type].to_s.downcase
      return error(I18n.t('teams.dropdown.errors.invalid_type')) unless VALID_TYPES.include?(type)

      data = send(:"fetch_#{type}s")
      ServiceResponse.success(payload: {
        data:,
        total_pages:   data.respond_to?(:total_pages) ? data.total_pages : nil,
        current_page:  data.respond_to?(:current_page) ? data.current_page : nil
      })
    end

    private

    def fetch_users
      return TeamMember.none unless can?(@current_user, :global_read_member, @team)

      scope = @team.all_team_members
      if (q = @params[:search].to_s.strip).present?
        scope = scope.joins(:user).left_joins(:emails)
                     .where('"users".name LIKE :q OR "users".username LIKE :q OR "team_members".remark LIKE :q OR ("emails".email LIKE :q)', q: "%#{q}%")
      end
      scope
    end

    def fetch_groups
      Namespace.none
    end

    def fetch_repos
      repos = TeamPolicy::Scope.new(@current_user, @team).resolve_repos

      if @params[:source].to_s == 'sprint'
        excluded_ids = @params[:except_ids].to_s.split(',').map(&:to_i)
        admin_ids    = @team.admin_repos_by_user(@current_user).dropdown_filter.pluck(:id)
        repos        = repos.where(id: admin_ids - excluded_ids)
      end

      repos = repos.search(@params[:search].to_s.strip) if @params[:search].present?
      repos.page(page).per(per_page)
    end
  end
end
