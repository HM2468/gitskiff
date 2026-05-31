# frozen_string_literal: true

module Repos
  class UpdateService < Service::RepoBase
    def call(role = :default)
      if params[:repo][:visibility].present? && repo.visibility != params[:repo][:visibility].to_i
        unless can_with_reason?(current_user, :open_source, repo) { |reason| raise reason }
          raise 'You do not have permission to modify the open source properties of the repository'
        end
      end

      ticket_template_option = params[:repo].delete(:ticket_template_option)
      if ticket_template_option.present?
        user_ent_template = ticket_template_option == Repo::USE_TEAM_TEMPLATE
        repo.use_team_template = user_ent_template
        repo.use_repo_template = !user_ent_template
      end
      params[:repo].delete(:tickets_tracker)
      params[:repo].delete(:tickets_tracker_id)
      params[:repo].delete(:namespace_id)
      params[:repo].delete(:public) if repo.in_team? && params[:repo][:public] == '1' && !repo.visibility_public?
      params[:repo].delete(:forbid_force_push) unless repo.is_paid_team_repo?

      params[:repo].delete(:public) if !repo.namespace.can_close_source_repo? && params[:repo][:public] != '1'

      Repo.transaction do
        if params[:repo][:path].present? && repo.path != params[:repo][:path]
          repo.path = params[:repo][:path]
        end

        if params[:repo][:default_branch].present? && repo.default_branch != params[:repo][:default_branch]
          new_branch = params[:repo][:default_branch]

          if repo.repository.exists?
            repo.update_default_branch(new_branch)
          end
        end

        params[:language] = params[:repo].delete(:lang_id) if params[:repo][:lang_id].present?

        if params[:repo][:readonly_pull_request].present?
          repo.readonly_pull_request = params[:repo][:readonly_pull_request] == '1'
          params[:repo].delete(:readonly_pull_request)
        end

        if params[:repo][:readonly_ticket].present?
          repo.readonly_ticket = params[:repo][:readonly_ticket] == '1'
          params[:repo].delete(:readonly_ticket)
        end

        team = repo.team
        if team
          if params[:repo_creator] && repo.creator.username != params[:repo_creator]
            if (creator = team.users.find_by_username(params[:repo_creator])).blank?
              raise 'The specified owner does not exist in this team'
            else
              repo.changed_owner(creator)
            end
          end
        end

        pr_default_policy

        repo.assign_attributes(params[:repo].except(:default_branch), as: role)

        can_update_path_with_namespace = Repo.can_update_path_with_namespace?(repo.namespace_id, params[:repo][:path], repo.id) && repo.path_changed?
        if can_update_path_with_namespace
          raise 'An identical address repository already exists (case insensitive)'
        end

        can_update_path_with_name = Repo.can_update_path_with_name?(repo.namespace_id, params[:repo][:name], repo.id) && repo.name_changed?
        if can_update_path_with_name
          raise 'A repository with the same name already exists (case insensitive)'
        end

        if params[:language].present? && params[:language].to_i != repo.lang_id && repo.valid?
          RepoTagRef.find_by(repo_id: repo.id, repo_tag_id: repo.lang_id)&.destroy
          lang = RepoTag.find_by(id: params[:language]) if params[:language].to_i != 0

          if lang
            RepoTagRef.find_or_create_by(repo_id: repo.id, repo_tag_id: lang.id)
            repo.assign_attributes(lang_id: lang.id)
          else
            repo.assign_attributes(lang_id: 0)
          end

          Rails.cache.delete("uniq_group_repo_tags:#{repo.namespace_id}")
        end
      end
      repo.save
    end

    private

    def pr_default_policy
      merge_enabled  = params.dig(:repo, :merge_enabled).nil?  ? repo.merge_enabled  : params.dig(:repo, :merge_enabled)  == '1'
      squash_enabled = params.dig(:repo, :squash_enabled).nil? ? repo.squash_enabled : params.dig(:repo, :squash_enabled) == '1'
      rebase_enabled = params.dig(:repo, :rebase_enabled).nil? ? repo.rebase_enabled : params.dig(:repo, :rebase_enabled) == '1'

      enabled_map = { 'merge' => merge_enabled, 'squash' => squash_enabled, 'rebase' => rebase_enabled }

      if params[:repo][:merge_enabled].present?
        repo.merge_enabled = merge_enabled
        params[:repo].delete(:merge_enabled)
      end

      if params[:repo][:squash_enabled].present?
        repo.squash_enabled = squash_enabled
        params[:repo].delete(:squash_enabled)
      end

      if params[:repo][:rebase_enabled].present?
        repo.rebase_enabled = rebase_enabled
        params[:repo].delete(:rebase_enabled)
      end

      raise 'Please select at least one merge method' if enabled_map.values.none?

      if params[:repo][:pr_merge_default_option].present?
        repo.repo_info.pr_merge_default_option = params[:repo][:pr_merge_default_option]
        params[:repo].delete(:pr_merge_default_option)
        raise 'The selected merge method is not checked, so it cannot be the default merge method' unless enabled_map[repo.repo_info.pr_merge_default_option]
      end
    end
  end
end
