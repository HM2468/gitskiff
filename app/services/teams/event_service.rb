# encoding: utf-8

module Teams
  class EventService < ::Teams::BaseService
    attr_accessor :options

    def initialize(*args, &block)
      @options = {
        start_created_at: nil,
        end_created_at: nil,
        repo_ids: nil,
        user_ids: [],
        target_types: [],
        targets: [],
        outsourced_repo_ids: [],
        outsourced_user_ids: [],
        show_all: false,
        exclude_actions: [],
        # scope: this option only for sql func
        scope: nil
      }
      super
    end

    def perf_events(prev_id = nil, limit = 20)
      if params[:day].to_i > 0
        options[:start_created_at] = (Time.now - params[:day].to_i.days).to_i
      else
        if params[:start_date].present?
          start_date = Time.parse(params[:start_date]) rescue Time.now
          options[:start_created_at] = start_date.to_i
        end
        if params[:end_date].present?
          end_date = Time.parse(params[:end_date]) rescue Time.now
          options[:end_created_at] = end_date.end_of_day.to_i
        end
      end

      options[:scope] = params[:scope]
      case params[:scope]
      when 'repo'
        options[:repo_ids] = repo_ids
        options[:target_types] = [ 'Repo', nil ]
        options[:show_all] = true
      when 'ticket'
        options[:repo_ids] = repo_ids
        options[:target_types] = [ 'Ticket' ]
        options[:show_all] = true
      when 'my'
        options[:repo_ids] = repo_ids
        options[:user_ids] = [ current_user.id ]
        options[:show_all] = true
        options[:exclude_actions] = [ Event::SYNCED ]
      when 'outsource'
        perf_filter_by_outsourced
        options[:exclude_actions] = [ Event::SYNCED ]
      when 'sprint'
        options[:targets] = [
          { target_type: 'Ticket', target_ids: params[:ticket_ids] }
        ]
        options[:show_all] = true
      else
        options[:repo_ids] = repo_ids
        options[:show_all] = true
        options[:exclude_actions] = [ Event::SYNCED ]
      end
      if params[:username].present?
        user = User.find_by(username: params[:username])
        if user.present?
          options[:user_ids] = [ user.id ]
          options[:show_all] = true
        end
      end

      Adapters::Event.with_team(team.id, prev_id, limit, options)
    end

    protected

    def perf_filter_by_outsourced
      contractor_role = team.team_roles.find_by(ident: TeamRole::CONTRACTOR)
      if contractor_role.present?
        outsourced_user_ids = team.team_members.where(role_id: contractor_role.id).pluck(:user_id)
      else
        outsourced_user_ids = []
      end
      if repo_ids.present? && outsourced_user_ids.present?
        options[:repo_ids] = repo_ids
        options[:outsourced_user_ids] = outsourced_user_ids
        options[:show_all] = true
      elsif outsourced_user_ids.present?
        options[:outsourced_user_ids] = outsourced_user_ids
        options[:show_all] = true
      elsif repo_ids.present?
        options[:repo_ids] = repo_ids
        options[:show_all] = true
      else
        options[:repo_ids] = [ 0 ]
        options[:outsourced_user_ids] = [ 0 ]
        options[:show_all] = false
      end
    end

    def repo_ids
      @repo_ids ||= begin
        repos = TeamPolicy::Scope.new(current_user, @team).resolve_repos
        repo_ids = repos.pluck(:id)
        if params[:repo_id].present?
          repo_id = params[:repo_id].to_i
          if repo_ids.present? && !repo_ids.include?(repo_id)
            repo_ids = []
          else
            repo_ids = [ repo_id ]
          end
        end

        unless params[:scope] == 'outsource' || params[:repo_id].present?
          repo_ids = repo_ids | [ 0 ]
        end
        repo_ids
      end
    end
  end
end
