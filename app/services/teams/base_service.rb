# frozen_string_literal: true

module Teams
  # Base class for all team-scoped service objects.
  # Inherits team accessor, authorize!, success/error helpers from Service::TeamBase.
  class BaseService < Service::TeamBase
    include Gitskiff::Utils::StrongMemoize

    # controller is kept for legacy callers that pass it; it is not used by new services.
    def initialize(team, current_user = nil, params = {}, controller = nil)
      super(team, current_user, params)
      @controller = controller
    end

    class << self
      # params[:team] name path from
      # params[:team_info]
      def create_team(current_user, params)
        check_params!(current_user, params)
        create_from = current_user.present? ? 'old-user-create' : 'new-user-create'
        from        = params[:team][:from].present? ? "#{params[:team][:from]}->#{create_from}" : create_from
        username    = current_user&.username || generate_username_by_path(params[:team][:path])
        user        = current_user || User.new(username:, force_random_password: true)
        email       = current_user&.email || user.virtual_email_without_id

        team, admin_user = ActiveRecord::Base.transaction do
          team = Team.create!(
            name:     params[:team][:name],
            path:     params[:team][:path],
            from:,
            public:   false,
            level:    1,
            owner_id: current_user.try(:id) || User.first.id,
            email:,
          )
          around_create_team(team, params, current_user)

          if current_user.present?
            create_team_owner!(current_user, team)
          else
            password    = params[:team][:password]
            user_params = {
              name:                  'Admin',
              email:,
              username:,
              password:,
              password_confirmation: password
            }

            team_role = team.team_roles.find_by_ident(TeamRole::OWNER)
            admin_user      = team.create_user(user_params, team_role&.id, true)
            team.update!(owner_id: admin_user.id)
          end

          ::Teams::Ticket::StateService.new(team).create_type_states_template
          [ team, admin_user ]
        end
        Team::ManageJob.perform_later('after_create_team', team.id)
        [ team, admin_user ]
      end

      def around_create_team(team, params, current_user)
        team.reload

        team.create_team_info!({})

        team.team_roles.create(Team.builtin_roles)
        default_role = team.team_roles.find_by_ident(TeamRole::MEMBER)
        team.team_info.update(default_role_id: default_role.id) if default_role.present?
        team.team_info.update_attribute(:version, true)
      end

      def check_user!(current_user, params)
        params[:team][:from] = params[:team][:from].present? ? "#{params[:team][:from]}->user-upgrade" : 'user-upgrade'
        result, message = Namespace.check_valid_path(params[:new_user_username])
        raise message unless result
        current_user
      end

      def check_params!(current_user, params, check_path = true)
        if params[:education].blank?
          if !params[:team].is_a?(Hash)
            raise 'Information filled incorrectly, please retry'

          end
        else
          raise 'School full name cannot be empty' if params[:education][:school_name].blank?
          raise 'Teacher name cannot be empty' if params[:education][:teacher_name].blank?
        end

        raise 'Only supports at least two characters, Chinese/English/numbers/underscore/hyphen/parentheses, cannot start or end with an underscore/hyphen, cannot contain' if !(params[:team][:name].to_s.strip =~ Gitskiff::Regex.group_name_regex)
        if check_path.present?
          result, message = Namespace.check_valid_path(params[:team][:path])
          raise message unless result
        end
      end

      def team_transfer_user(team, current_user, user, remove_current_user = false)
        ActiveRecord::Base.transaction do
          team.update(owner_id: user.id, email: user.email)
          m = TeamMember.find_by_user_id_and_team_id(user.id, team.id)
          m.update(role_id: team.team_roles.find_by_ident(TeamRole::OWNER).try(:id)) if m.present?
          TeamLog.add_log(current_user, user, team, TeamLog::EN_TRANSFER, user.name)
          if remove_current_user.present?
            Teams::Admin::MemberService.move_user_outside_team(current_user, current_user, team)
          else
            current_member = TeamMember.find_by_user_id_and_team_id(current_user.id, team.id)
            current_member.update(role_id: team.team_roles.find_by_ident(TeamRole::MANAGER).try(:id))
          end
        end
      end

      def change_owner_backend(team, operator, current_owner, new_owner, reason)
        if new_owner.nil?
          error_message = 'Target user does not exist'
        elsif team.team_members.find_by(user_id: new_owner.id).nil?
          error_message = 'The target user is no longer a team member'
        elsif !new_owner.team_member(team)&.active?
          error_message = 'Cannot transfer to locked Users, please unlock if necessary'
        end
        msg = {}
        if error_message.present?
          msg[:alert] = error_message
          msg
        else
          begin
            ActiveRecord::Base.transaction do
              team.update(owner_id: new_owner.id, email: new_owner.email)
              being_new_owner = TeamMember.find_by_user_id_and_team_id(new_owner.id, team.id)
              being_new_owner.update(role_id: team.team_roles.find_by_ident(TeamRole::OWNER).id) if being_new_owner.present?
              TeamLog.add_log(operator, new_owner, team, TeamLog::BACKEND_TRANSFER, new_owner.name, reason)
              previous_owner = TeamMember.find_by_user_id_and_team_id(current_owner.id, team.id)
              previous_owner.update(role_id: team.team_roles.find_by_ident(TeamRole::MANAGER).id)
            end
            msg[:notice] = 'Successfully changed team owner'

          rescue Exception => e
            msg[:alert] = 'Failed to change team owner'
          end
          msg
        end
      end

      def create_team_owner!(user, team)
        owner_params = {
          team_id: team.id,
          user_id: user.id,
          active: true,
          access_level: 0,
          role_id: team.team_roles.find_by_ident(TeamRole::OWNER).id
        }
        TeamMember.create!(owner_params)
      end

      def generate_username_by_path(team_path, i = 0)
        while User.find_by_username(User.format_username("#{team_path}_#{i}"))
          i += 1
        end

        User.format_username("#{team_path}_#{i}")
      end
    end

    def user_filter_records(records)
      if repo_ids = user_filter_repo_ids
        records = records.where(repo_id: repo_ids)
      end
      records
    end

    def user_filter_repo_ids
      repo_ids = TeamPolicy::Scope.new(current_user, @team).resolve_repo_ids
      repo_ids << 0
      repo_ids
    end

    def user_filter_repos
      TeamPolicy::Scope.new(current_user, @team).resolve_repos
    end
  end
end
